"""Acceso a datos sobre DynamoDB (tabla global multi-región)."""

from __future__ import annotations

import os
from typing import Any, Protocol

from orders.models import Order


class OrderRepository(Protocol):
    def save(self, order: Order) -> None: ...
    def get(self, order_id: str) -> dict[str, Any] | None: ...
    def ping(self) -> bool: ...


class DynamoOrderRepository:
    """Implementación real. boto3 se importa de forma diferida (lo provee Lambda)."""

    def __init__(self, table_name: str | None = None, table: Any = None) -> None:
        if table is None:
            import boto3  # noqa: PLC0415

            table = boto3.resource("dynamodb").Table(table_name or os.environ["TABLE_NAME"])
        self._table = table

    def save(self, order: Order) -> None:
        # Escritura condicional: idempotencia ante reintentos del cliente/SDK.
        self._table.put_item(
            Item=order.to_item(),
            ConditionExpression="attribute_not_exists(pk)",
        )

    def get(self, order_id: str) -> dict[str, Any] | None:
        resp = self._table.get_item(Key={"pk": f"ORDER#{order_id}"})
        return resp.get("Item")

    def ping(self) -> bool:
        # Lectura barata para el health check profundo.
        self._table.get_item(Key={"pk": "HEALTH#ping"})
        return True
