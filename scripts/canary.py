#!/usr/bin/env python3
"""Despliegue canary con división de tráfico de Cloud Run y rollback automático.

Flujo por servicio y región:
  1. Publica la revisión nueva SIN tráfico (--no-traffic) con la etiqueta `canary`.
  2. Verificación previa al tráfico: /health de la URL etiquetada debe responder 200
     y reportar la versión esperada (0 % de usuarios expuestos).
  3. Mueve el tráfico por pasos (por defecto 10 % -> 50 % -> 100 %). En cada paso
     espera la ventana de observación y consulta en Cloud Monitoring las métricas
     de la revisión nueva: tasa de 5xx, latencia p95 y p99.
  4. Si alguna métrica supera su umbral -> ROLLBACK: 100 % a la revisión estable
     anterior, y el script termina con código 1 (el pipeline queda en rojo).

Uso:
  scripts/canary.py --service academico-api --region us-central1 \
      --image us-central1-docker.pkg.dev/.../api@sha256:... --version 1a2b3c4

  scripts/canary.py --service academico-api --region us-central1 --rollback
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time
import urllib.request
from dataclasses import dataclass, field

# --------------------------------------------------------------------------
# Lógica de decisión (pura y probada en tests/test_canary.py)
# --------------------------------------------------------------------------


@dataclass(frozen=True)
class Umbrales:
    """Criterios de rollback. Coinciden con los SLO de infra/variables.tf."""

    tasa_5xx_max: float = 0.01  # 1 % de respuestas 5xx en la revisión nueva
    p95_max_ms: float = 300.0
    p99_max_ms: float = 1000.0
    min_solicitudes: int = 20  # por debajo no hay evidencia estadística suficiente


@dataclass
class Metricas:
    solicitudes: int
    errores_5xx: int
    p95_ms: float | None
    p99_ms: float | None

    @property
    def tasa_5xx(self) -> float:
        return self.errores_5xx / self.solicitudes if self.solicitudes else 0.0


@dataclass
class Decision:
    continuar: bool
    motivos: list[str] = field(default_factory=list)
    evidencia_suficiente: bool = True


def evaluar(m: Metricas, u: Umbrales = Umbrales()) -> Decision:
    """Decide si el canary puede avanzar al siguiente paso."""
    motivos = []
    if m.solicitudes >= 1 and m.tasa_5xx > u.tasa_5xx_max:
        # Los errores se evalúan aunque haya poco tráfico: 1 error de 5 ya es señal.
        motivos.append(f"tasa 5xx {m.tasa_5xx:.2%} > {u.tasa_5xx_max:.2%}")
    if m.p95_ms is not None and m.p95_ms > u.p95_max_ms:
        motivos.append(f"p95 {m.p95_ms:.0f} ms > {u.p95_max_ms:.0f} ms")
    if m.p99_ms is not None and m.p99_ms > u.p99_max_ms:
        motivos.append(f"p99 {m.p99_ms:.0f} ms > {u.p99_max_ms:.0f} ms")
    suficiente = m.solicitudes >= u.min_solicitudes
    return Decision(continuar=not motivos, motivos=motivos, evidencia_suficiente=suficiente)


def pasos_validos(pasos: list[int]) -> list[int]:
    """Normaliza los porcentajes: crecientes, entre 1 y 100, terminando en 100."""
    limpios = sorted({p for p in pasos if 0 < p <= 100})
    if not limpios or limpios[-1] != 100:
        limpios.append(100)
    return limpios


# --------------------------------------------------------------------------
# Integración con gcloud y Cloud Monitoring
# --------------------------------------------------------------------------


def gcloud(*args: str, capturar: bool = True) -> str:
    cmd = ["gcloud", *args, "--quiet"]
    print("$", " ".join(cmd), flush=True)
    res = subprocess.run(cmd, check=True, text=True, capture_output=capturar)  # noqa: S603  # nosec B603 B607
    return res.stdout.strip() if capturar else ""


def describir(servicio: str, region: str) -> dict:
    return json.loads(gcloud("run", "services", "describe", servicio, "--region", region,
                             "--format", "json"))


def revision_estable(desc: dict) -> str | None:
    """Revisión que hoy recibe el mayor porcentaje de tráfico."""
    trafico = [t for t in desc.get("status", {}).get("traffic", []) if t.get("percent")]
    if not trafico:
        return None
    return max(trafico, key=lambda t: t["percent"]).get("revisionName")


def url_etiqueta(desc: dict, etiqueta: str) -> str | None:
    for t in desc.get("status", {}).get("traffic", []):
        if t.get("tag") == etiqueta:
            return t.get("url")
    return None


def verificar_salud(url: str, version: str, intentos: int = 10) -> None:
    token = gcloud("auth", "print-identity-token", f"--audiences={url}")
    if not url.startswith("https://"):
        raise RuntimeError(f"URL no HTTPS: {url}")
    req = urllib.request.Request(f"{url}/health", headers={"Authorization": f"Bearer {token}"})  # noqa: S310
    for i in range(1, intentos + 1):
        try:
            with urllib.request.urlopen(req, timeout=10) as r:  # noqa: S310  # nosec B310 (URL https validada)
                cuerpo = json.loads(r.read())
            if r.status == 200 and version in cuerpo.get("version", ""):
                print(f"Pre-tráfico OK: {cuerpo}")
                return
            print(f"Intento {i}: respuesta inesperada {cuerpo}")
        except Exception as exc:  # noqa: BLE001
            print(f"Intento {i}: {type(exc).__name__}: {exc}")
        time.sleep(3)
    raise RuntimeError("La revisión nueva no pasó la verificación previa al tráfico")


def consultar_metricas(proyecto: str, servicio: str, revision: str, minutos: int) -> Metricas:
    from google.cloud import monitoring_v3

    cliente = monitoring_v3.MetricServiceClient()
    fin = time.time()
    intervalo = monitoring_v3.TimeInterval(
        end_time={"seconds": int(fin)}, start_time={"seconds": int(fin - minutos * 60)}
    )
    base = (
        f'resource.type="cloud_run_revision" AND resource.labels.service_name="{servicio}" '
        f'AND resource.labels.revision_name="{revision}"'
    )

    def suma(filtro: str) -> int:
        total = 0
        agg = monitoring_v3.Aggregation(
            alignment_period={"seconds": minutos * 60},
            per_series_aligner=monitoring_v3.Aggregation.Aligner.ALIGN_SUM,
            cross_series_reducer=monitoring_v3.Aggregation.Reducer.REDUCE_SUM,
        )
        for serie in cliente.list_time_series(name=f"projects/{proyecto}", filter=filtro,
                                              interval=intervalo, aggregation=agg):
            total += sum(int(p.value.int64_value) for p in serie.points)
        return total

    def percentil(aligner) -> float | None:
        agg = monitoring_v3.Aggregation(
            alignment_period={"seconds": minutos * 60}, per_series_aligner=aligner,
            cross_series_reducer=monitoring_v3.Aggregation.Reducer.REDUCE_MAX,
        )
        valores = [
            p.value.double_value
            for s in cliente.list_time_series(
                name=f"projects/{proyecto}",
                filter=f'{base} AND metric.type="run.googleapis.com/request_latencies"',
                interval=intervalo, aggregation=agg)
            for p in s.points
        ]
        return max(valores) if valores else None

    conteo = f'{base} AND metric.type="run.googleapis.com/request_count"'
    A = monitoring_v3.Aggregation.Aligner
    return Metricas(
        solicitudes=suma(conteo),
        errores_5xx=suma(f'{conteo} AND metric.labels.response_code_class="5xx"'),
        p95_ms=percentil(A.ALIGN_PERCENTILE_95),
        p99_ms=percentil(A.ALIGN_PERCENTILE_99),
    )


def rollback(servicio: str, region: str, estable: str | None, motivo: str) -> None:
    print(f"::error::ROLLBACK de {servicio} ({region}): {motivo}")
    if estable:
        gcloud("run", "services", "update-traffic", servicio, "--region", region,
               f"--to-revisions={estable}=100", capturar=False)
        print(f"Tráfico restaurado: 100 % a {estable}")


def desplegar(a: argparse.Namespace) -> int:
    u = Umbrales(a.max_5xx, a.max_p95, a.max_p99, a.min_solicitudes)
    estable = revision_estable(describir(a.service, a.region))
    sufijo = a.version[:12].lower()
    nueva = f"{a.service}-{sufijo}"
    print(f"Estable: {estable} | Nueva: {nueva} | Pasos: {a.pasos} | Ventana: {a.ventana} min")

    gcloud("run", "deploy", a.service, "--region", a.region, "--image", a.image,
           "--revision-suffix", sufijo, "--no-traffic", "--tag", "canary", capturar=False)

    url = url_etiqueta(describir(a.service, a.region), "canary")
    if url and not a.omitir_salud:
        try:
            verificar_salud(url, sufijo)
        except RuntimeError as exc:
            rollback(a.service, a.region, estable, str(exc))
            return 1

    if estable is None or estable == nueva:
        gcloud("run", "services", "update-traffic", a.service, "--region", a.region,
               f"--to-revisions={nueva}=100", capturar=False)
        print("Primera revisión o sin cambios: 100 % directo.")
        return 0

    for pct in pasos_validos(a.pasos):
        gcloud("run", "services", "update-traffic", a.service, "--region", a.region,
               f"--to-revisions={nueva}={pct},{estable}={100 - pct}" if pct < 100
               else f"--to-revisions={nueva}=100", capturar=False)
        if pct == 100:
            break
        print(f"--- {pct} % del tráfico en {nueva}; observando {a.ventana} min ---")
        time.sleep(a.ventana * 60)
        m = consultar_metricas(a.project, a.service, nueva, a.ventana)
        d = evaluar(m, u)
        print(f"Métricas {pct} %: {m} -> continuar={d.continuar} "
              f"evidencia_suficiente={d.evidencia_suficiente} {d.motivos}")
        if not d.continuar:
            rollback(a.service, a.region, estable, "; ".join(d.motivos))
            return 1
        if not d.evidencia_suficiente and a.exigir_evidencia:
            rollback(a.service, a.region, estable, f"solo {m.solicitudes} solicitudes observadas")
            return 1

    gcloud("run", "services", "update-traffic", a.service, "--region", a.region,
           "--remove-tags", "canary", capturar=False)
    print(f"Canary completado: 100 % en {nueva}")
    return 0


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--project", default="transglobal-gcp-pr")
    p.add_argument("--service", required=True)
    p.add_argument("--region", default="us-central1")
    p.add_argument("--image")
    p.add_argument("--version", default="manual")
    p.add_argument("--pasos", type=int, nargs="+", default=[10, 50, 100])
    p.add_argument("--ventana", type=int, default=5, help="minutos de observación por paso")
    p.add_argument("--max-5xx", type=float, default=0.01)
    p.add_argument("--max-p95", type=float, default=300.0)
    p.add_argument("--max-p99", type=float, default=1000.0)
    p.add_argument("--min-solicitudes", type=int, default=20)
    p.add_argument("--exigir-evidencia", action="store_true",
                   help="hace rollback si no hay suficientes solicitudes para decidir")
    p.add_argument("--omitir-salud", action="store_true",
                   help="omite /health previo (para servicios sin URL etiquetada accesible)")
    p.add_argument("--rollback", action="store_true", help="rollback manual a la revisión anterior")
    a = p.parse_args(argv)

    if a.rollback:
        desc = describir(a.service, a.region)
        revisiones = json.loads(gcloud("run", "revisions", "list", "--service", a.service,
                                       "--region", a.region, "--format", "json",
                                       "--sort-by", "~metadata.creationTimestamp"))
        actual = revision_estable(desc)
        anterior = next((r["metadata"]["name"] for r in revisiones
                         if r["metadata"]["name"] != actual), None)
        rollback(a.service, a.region, anterior, "rollback manual solicitado")
        return 0
    if not a.image:
        p.error("--image es obligatorio para desplegar")
    return desplegar(a)


if __name__ == "__main__":
    sys.exit(main())
