"""Reglas del validador de mínimo privilegio en ejecución (scripts/validar_iam.py)."""

from conftest import cargar

v = cargar("validar_iam", "scripts/validar_iam.py")
SA = "serviceAccount:academico-funcion@transglobal-gcp-pr.iam.gserviceaccount.com"


def test_politica_correcta_sin_hallazgos():
    politica = {"bindings": [{"role": "roles/datastore.user", "members": [SA],
                              "condition": {"expression": "resource.name.startsWith(...)"}}]}
    assert v.hallazgos_proyecto(politica, "") == []


def test_rol_primitivo_detectado():
    politica = {"bindings": [{"role": "roles/editor", "members": [SA]}]}
    assert any("primitivo" in h for h in v.hallazgos_proyecto(politica, ""))


def test_rol_de_proyecto_sin_condicion_detectado():
    politica = {"bindings": [{"role": "roles/datastore.user", "members": [SA]}]}
    assert any("sin condición" in h for h in v.hallazgos_proyecto(politica, ""))


def test_invocador_publico_e_inesperado_detectados():
    esperado = "serviceAccount:academico-gateway@p.iam.gserviceaccount.com"
    politica = {"bindings": [{"role": "roles/run.invoker",
                              "members": [esperado, "allUsers", "user:alguien@example.com"]}]}
    hallazgos = v.hallazgos_invocadores(politica, {esperado}, "academico-api")
    assert len(hallazgos) == 2
