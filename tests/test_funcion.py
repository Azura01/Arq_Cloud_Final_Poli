import base64
import json

import pytest
from cloudevents.http import CloudEvent
from google.api_core.exceptions import AlreadyExists, ServiceUnavailable

EVENTO = {
    "event_id": "ba2d22a7-353c-4b72-975b-74791e634356",
    "tipo_evento": "TRANSACCION_REGISTRADA",
    "monto": "150000",
    "moneda": "COP",
    "fecha": "2026-12-01T23:48:00.381237Z",
}


def cloud_event(payload):
    """Construye el CloudEvent que Eventarc entrega para un mensaje de Pub/Sub."""
    data = base64.b64encode(json.dumps(payload).encode()).decode()
    atributos = {
        "type": "google.cloud.pubsub.topic.v1.messagePublished",
        "source": "//pubsub.googleapis.com/projects/p/topics/t",
    }
    return CloudEvent(atributos, {"message": {"data": data, "messageId": "m-1"}})


class FirestoreFalso:
    """Doble de Firestore: create() falla si el documento ya existe, como el real."""

    def __init__(self, error=None):
        self.docs = {}
        self.error = error

    def collection(self, nombre):
        return self

    def document(self, doc_id):
        return DocumentoFalso(self, doc_id)


class DocumentoFalso:
    def __init__(self, db, doc_id):
        self.db, self.doc_id = db, doc_id

    def create(self, datos):
        if self.db.error:
            raise self.db.error
        if self.doc_id in self.db.docs:
            raise AlreadyExists("existe")
        self.db.docs[self.doc_id] = datos


def estados(capsys):
    return [json.loads(linea)["status"] for linea in capsys.readouterr().out.strip().splitlines()]


def test_primera_entrega_crea_documento(funcion, capsys):
    funcion._db = FirestoreFalso()
    funcion.procesar_evento(cloud_event(EVENTO))
    assert EVENTO["event_id"] in funcion._db.docs
    assert estados(capsys) == ["CREATED"]


def test_entrega_repetida_es_duplicate_y_no_reescribe(funcion, capsys):
    funcion._db = FirestoreFalso()
    funcion.procesar_evento(cloud_event(EVENTO))
    funcion.procesar_evento(cloud_event(EVENTO))
    assert len(funcion._db.docs) == 1
    assert estados(capsys) == ["CREATED", "DUPLICATE"]


def test_evento_invalido_no_lanza_excepcion(funcion, capsys):
    # No lanzar = ack: el mensaje no se reintenta porque nunca será válido.
    funcion._db = FirestoreFalso()
    funcion.procesar_evento(cloud_event({"event_id": "x"}))
    assert funcion._db.docs == {}
    assert estados(capsys) == ["INVALID"]


def test_error_transitorio_se_propaga_para_reintento(funcion):
    funcion._db = FirestoreFalso(error=ServiceUnavailable("firestore caído"))
    with pytest.raises(ServiceUnavailable):
        funcion.procesar_evento(cloud_event(EVENTO))


# ---------------------------------------------------------------- Entrega 3
def sobre_push(payload):
    """Cuerpo que envía una suscripción PUSH de Pub/Sub (infra/pubsub.tf)."""
    data = base64.b64encode(json.dumps(payload).encode()).decode()
    return {"message": {"data": data, "messageId": "m-push-1"},
            "subscription": "projects/p/subscriptions/academico-funcion-push"}


def llamar_push(funcion, cuerpo, path="/"):
    import flask

    app = flask.Flask("prueba")
    with app.test_request_context(path, method="POST", json=cuerpo):
        return funcion.procesar_push(flask.request)


def test_push_crea_documento_y_responde_204(funcion, capsys):
    funcion._db = FirestoreFalso()
    _, codigo = llamar_push(funcion, sobre_push(EVENTO))
    assert codigo == 204
    assert EVENTO["event_id"] in funcion._db.docs
    assert estados(capsys) == ["CREATED"]


def test_push_duplicado_responde_204_sin_reescribir(funcion, capsys):
    funcion._db = FirestoreFalso()
    llamar_push(funcion, sobre_push(EVENTO))
    _, codigo = llamar_push(funcion, sobre_push(EVENTO))
    assert codigo == 204 and len(funcion._db.docs) == 1
    assert estados(capsys) == ["CREATED", "DUPLICATE"]


def test_push_error_transitorio_propaga_para_nack(funcion):
    # Una excepción no capturada produce HTTP 500 -> Pub/Sub reintenta.
    funcion._db = FirestoreFalso(error=ServiceUnavailable("firestore caído"))
    with pytest.raises(ServiceUnavailable):
        llamar_push(funcion, sobre_push(EVENTO))


def test_push_sobre_vacio_es_invalido_y_se_confirma(funcion, capsys):
    funcion._db = FirestoreFalso()
    _, codigo = llamar_push(funcion, {})
    assert codigo == 204 and estados(capsys) == ["INVALID"]


def test_health_de_la_funcion(funcion):
    cuerpo, codigo = llamar_push(funcion, None, path="/health")
    assert codigo == 200 and cuerpo["estado"] == "ok"


def test_hash_integridad_detecta_alteraciones(funcion, monkeypatch):
    monkeypatch.setattr(funcion, "CLAVE_INTEGRIDAD", "clave-de-prueba")
    original = funcion.hash_integridad(EVENTO)
    alterado = funcion.hash_integridad({**EVENTO, "monto": "999999"})
    assert len(original) == 64 and original != alterado
    assert funcion.hash_integridad(dict(reversed(list(EVENTO.items())))) == original


def test_sin_clave_no_calcula_hash(funcion, monkeypatch):
    monkeypatch.setattr(funcion, "CLAVE_INTEGRIDAD", "")
    assert funcion.hash_integridad(EVENTO) is None
