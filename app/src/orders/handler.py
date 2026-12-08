"""Punto de entrada Lambda de la Orders API.

Observabilidad integrada con AWS Lambda Powertools:
  * Logger  -> logs JSON estructurados con correlation_id (trazabilidad).
  * Tracer  -> segmentos X-Ray (traza distribuida API Gateway -> Lambda -> DynamoDB).
  * Metrics -> métricas de negocio en formato EMF (OrdersCreated, OrderValue...).
"""

from __future__ import annotations

import json
import os
from decimal import Decimal
from typing import Any

from aws_lambda_powertools import Logger, Metrics, Tracer
from aws_lambda_powertools.event_handler import APIGatewayRestResolver, Response
from aws_lambda_powertools.logging import correlation_paths
from aws_lambda_powertools.metrics import MetricUnit
from aws_lambda_powertools.utilities.typing import LambdaContext

from orders import __version__
from orders.models import ValidationError, parse_order
from orders.repository import DynamoOrderRepository, OrderRepository

SERVICE = os.getenv("POWERTOOLS_SERVICE_NAME", "orders-api")

logger = Logger(service=SERVICE)
tracer = Tracer(service=SERVICE)
metrics = Metrics(namespace=os.getenv("POWERTOOLS_METRICS_NAMESPACE", "OrdersPlatform"))
app = APIGatewayRestResolver()

_repository: OrderRepository | None = None


def get_repository() -> OrderRepository:
    """Repositorio perezoso y reutilizado entre invocaciones (warm start)."""
    global _repository
    if _repository is None:
        _repository = DynamoOrderRepository()
    return _repository


def set_repository(repo: OrderRepository | None) -> None:
    """Inyección de dependencias para pruebas."""
    global _repository
    _repository = repo


def _json(status: int, body: Any) -> Response:
    return Response(
        status_code=status,
        content_type="application/json",
        body=json.dumps(body, default=_default),
        headers={"X-App-Version": os.getenv("APP_VERSION", __version__)},
    )


def _default(value: Any) -> Any:
    if isinstance(value, Decimal):
        return float(value)
    raise TypeError(f"Tipo no serializable: {type(value)!r}")


@app.get("/health")
@tracer.capture_method
def health() -> Response:
    """Health check usado por smoke tests, hook de pre-tráfico y Route 53."""
    deep = (app.current_event.query_string_parameters or {}).get("deep") == "true"
    status = {"status": "ok", "version": os.getenv("APP_VERSION", __version__)}
    if deep:
        status["dependencies"] = {"dynamodb": "ok" if get_repository().ping() else "fail"}
    return _json(200, status)


@app.post("/orders")
@tracer.capture_method
def create_order() -> Response:
    try:
        order = parse_order(app.current_event.json_body)
    except (ValidationError, json.JSONDecodeError) as exc:
        metrics.add_metric(name="OrderValidationFailed", unit=MetricUnit.Count, value=1)
        logger.info("Pedido rechazado por validación", extra={"reason": str(exc)})
        return _json(400, {"error": "validation_error", "message": str(exc)})

    tracer.put_annotation(key="customer_id", value=order.customer_id)
    get_repository().save(order)

    metrics.add_metric(name="OrdersCreated", unit=MetricUnit.Count, value=1)
    metrics.add_metric(name="OrderValue", unit=MetricUnit.NoUnit, value=float(order.total))
    logger.info("Pedido creado", extra={"order_id": order.order_id, "total": str(order.total)})
    return _json(201, order.to_item())


@app.get("/orders/<order_id>")
@tracer.capture_method
def get_order(order_id: str) -> Response:
    item = get_repository().get(order_id)
    if item is None:
        return _json(404, {"error": "not_found", "order_id": order_id})
    return _json(200, item)


@app.exception_handler(Exception)
def handle_unexpected(exc: Exception) -> Response:
    # Cuenta como error del servidor (5XX): consume presupuesto de error del SLO.
    logger.exception("Error no controlado")
    metrics.add_metric(name="UnhandledErrors", unit=MetricUnit.Count, value=1)
    return _json(500, {"error": "internal_error"})


@logger.inject_lambda_context(correlation_id_path=correlation_paths.API_GATEWAY_REST)
@tracer.capture_lambda_handler
@metrics.log_metrics(capture_cold_start_metric=True)
def lambda_handler(event: dict, context: LambdaContext) -> dict:
    return app.resolve(event, context)
