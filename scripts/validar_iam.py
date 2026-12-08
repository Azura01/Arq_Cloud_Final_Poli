#!/usr/bin/env python3
"""Valida el principio de mínimo privilegio sobre el proyecto REAL (post-apply).

Complementa las validaciones estáticas (OPA sobre el plan y Checkov): aquí se
inspecciona lo que efectivamente quedó en GCP, incluidos permisos otorgados a
mano por fuera de Terraform (deriva).

Falla (código 1) si encuentra:
  * roles primitivos (owner/editor/viewer) en cuentas de servicio academico-*;
  * roles de proyecto sin condición IAM para cuentas de runtime academico-*;
  * acceso público (allUsers/allAuthenticatedUsers) a los servicios de Cloud Run;
  * invocadores de Cloud Run distintos a los esperados;
  * llaves de cuenta de servicio creadas por usuarios (deben ser 0).

Uso: scripts/validar_iam.py --project transglobal-gcp-pr --sufijo "" --regiones us-central1 us-east1
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys

PRIMITIVOS = {"roles/owner", "roles/editor", "roles/viewer"}
PUBLICOS = {"allUsers", "allAuthenticatedUsers"}


def gcloud_json(*args: str):
    out = subprocess.run(["gcloud", *args, "--format=json"], check=True, text=True,  # noqa: S603, S607  # nosec B603 B607
                         capture_output=True).stdout
    return json.loads(out or "null")


def hallazgos_proyecto(politica: dict, sufijo: str) -> list[str]:
    """Analiza la política IAM del proyecto (función pura, probada)."""
    errores = []
    runtime = {f"academico-{c}{sufijo}" for c in ("api", "funcion", "push", "gateway")}
    for b in politica.get("bindings", []):
        for m in b.get("members", []):
            cuenta = m.split(":", 1)[-1].split("@")[0]
            if m.startswith("serviceAccount:") and cuenta.startswith("academico-"):
                if b["role"] in PRIMITIVOS:
                    errores.append(f"{m} tiene el rol primitivo {b['role']}")
                if cuenta in runtime and "condition" not in b:
                    errores.append(f"{m} tiene {b['role']} a nivel de proyecto sin condición IAM")
            if m in PUBLICOS:
                errores.append(f"{m} tiene {b['role']} a nivel de proyecto")
    return errores


def hallazgos_invocadores(politica: dict, esperados: set[str], servicio: str) -> list[str]:
    errores = []
    for b in politica.get("bindings", []):
        if b["role"] != "roles/run.invoker":
            continue
        for m in b.get("members", []):
            if m in PUBLICOS:
                errores.append(f"{servicio}: acceso público ({m})")
            elif m not in esperados:
                errores.append(f"{servicio}: invocador inesperado {m}")
    return errores


def main() -> int:
    p = argparse.ArgumentParser()
    p.add_argument("--project", default="transglobal-gcp-pr")
    p.add_argument("--sufijo", default="")
    p.add_argument("--regiones", nargs="+", default=["us-central1"])
    a = p.parse_args()

    sa = lambda c: f"serviceAccount:academico-{c}{a.sufijo}@{a.project}.iam.gserviceaccount.com"  # noqa: E731
    errores = hallazgos_proyecto(gcloud_json("projects", "get-iam-policy", a.project), a.sufijo)

    for region in a.regiones:
        for servicio, invocador in ((f"academico-api{a.sufijo}", sa("gateway")),
                                    (f"academico-funcion{a.sufijo}", sa("push"))):
            politica = gcloud_json("run", "services", "get-iam-policy", servicio,
                                   "--region", region, "--project", a.project)
            errores += hallazgos_invocadores(politica or {}, {invocador}, f"{servicio}/{region}")

    for c in ("api", "funcion", "push", "gateway"):
        llaves = gcloud_json("iam", "service-accounts", "keys", "list", "--managed-by=user",
                             f"--iam-account=academico-{c}{a.sufijo}@{a.project}.iam.gserviceaccount.com")
        if llaves:
            errores.append(f"academico-{c}{a.sufijo} tiene {len(llaves)} llave(s) de usuario")

    for e in errores:
        print(f"[FALLA] {e}")
    print(f"\nMínimo privilegio: {'OK' if not errores else f'{len(errores)} hallazgo(s)'}")
    return 1 if errores else 0


if __name__ == "__main__":
    sys.exit(main())
