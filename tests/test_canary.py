"""Criterios de avance y rollback del canary (scripts/canary.py)."""

import pytest
from conftest import cargar

canary = cargar("canary", "scripts/canary.py")
M, U = canary.Metricas, canary.Umbrales()


def test_revision_sana_avanza():
    d = canary.evaluar(M(solicitudes=500, errores_5xx=1, p95_ms=180, p99_ms=420))
    assert d.continuar and d.evidencia_suficiente and d.motivos == []


@pytest.mark.parametrize(
    ("metricas", "motivo"),
    [
        (M(500, 10, 150, 400), "tasa 5xx"),   # 2 % > 1 %
        (M(500, 0, 450, 600), "p95"),         # p95 450 > 300 ms
        (M(500, 0, 250, 1800), "p99"),        # p99 1800 > 1000 ms
    ],
)
def test_cada_umbral_dispara_rollback(metricas, motivo):
    d = canary.evaluar(metricas)
    assert not d.continuar and any(motivo in m for m in d.motivos)


def test_errores_con_poco_trafico_tambien_detienen():
    # 2 errores en 5 solicitudes: señal suficiente aunque no haya volumen.
    assert not canary.evaluar(M(5, 2, None, None)).continuar


def test_poco_trafico_sin_errores_marca_evidencia_insuficiente():
    d = canary.evaluar(M(5, 0, 120, 200))
    assert d.continuar and not d.evidencia_suficiente


def test_sin_trafico_no_divide_por_cero():
    assert M(0, 0, None, None).tasa_5xx == 0.0


@pytest.mark.parametrize(
    ("entrada", "esperado"),
    [([10, 50, 100], [10, 50, 100]), ([50, 10], [10, 50, 100]), ([0, 150, 25], [25, 100]), ([], [100])],
)
def test_pasos_se_normalizan(entrada, esperado):
    assert canary.pasos_validos(entrada) == esperado


def test_revision_estable_es_la_de_mayor_trafico():
    desc = {"status": {"traffic": [
        {"revisionName": "academico-api-aaa", "percent": 90},
        {"revisionName": "academico-api-bbb", "percent": 10, "tag": "canary", "url": "https://canary---x"},
    ]}}
    assert canary.revision_estable(desc) == "academico-api-aaa"
    assert canary.url_etiqueta(desc, "canary") == "https://canary---x"
