"""Valida los archivos de configuración antes de desplegarlos."""

from pathlib import Path

import yaml

RAIZ = Path(__file__).resolve().parent.parent


def openapi():
    return yaml.safe_load((RAIZ / "gateway/openapi.yaml").read_text(encoding="utf-8"))


def test_openapi_exige_api_key_global():
    spec = openapi()
    assert spec["swagger"] == "2.0"
    assert spec["securityDefinitions"]["api_key"]["in"] == "header"
    assert spec["security"] == [{"api_key": []}]


def test_health_no_exige_api_key():
    assert openapi()["paths"]["/health"]["get"]["security"] == []


def test_eventos_consume_la_cuota_definida():
    spec = openapi()
    limite = spec["x-google-management"]["quota"]["limits"][0]
    costo = spec["paths"]["/eventos"]["post"]["x-google-quota"]["metricCosts"]
    assert limite["metric"] in costo
    assert limite["values"]["STANDARD"] == 600
    assert "429" in spec["paths"]["/eventos"]["post"]["responses"]


def test_observabilidad_declarada_en_terraform():
    # Entrega 3: las 3 alertas JSON de la Entrega 2 pasan a infra/monitoring.tf,
    # ampliadas con SLO, burn rate, p95/p99 y frescura.
    tf = (RAIZ / "infra/monitoring.tf").read_text(encoding="utf-8")
    for recurso in ("google_monitoring_slo", "select_slo_burn_rate", "ALIGN_PERCENTILE_99",
                    "oldest_unacked_message_age", "num_undelivered_messages"):
        assert recurso in tf


def test_dockerfiles_reproducibles_y_sin_root():
    for comp in ("api", "funcion"):
        df = (RAIZ / comp / "Dockerfile").read_text(encoding="utf-8")
        assert "@sha256:" in df, "imagen base fijada por digest"
        assert "--require-hashes" in df
        assert "USER 10001" in df
