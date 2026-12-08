"""Modelos y validación de entrada del dominio de pedidos."""

from __future__ import annotations

from dataclasses import asdict, dataclass, field
from datetime import UTC, datetime
from decimal import Decimal, InvalidOperation
from uuid import uuid4

MAX_ITEMS = 50


class ValidationError(ValueError):
    """Error de validación de la petición del cliente (HTTP 400)."""


@dataclass(frozen=True)
class OrderItem:
    sku: str
    quantity: int
    unit_price: Decimal

    @property
    def subtotal(self) -> Decimal:
        return self.unit_price * self.quantity


@dataclass(frozen=True)
class Order:
    customer_id: str
    items: tuple[OrderItem, ...]
    order_id: str = field(default_factory=lambda: str(uuid4()))
    status: str = "CREATED"
    created_at: str = field(default_factory=lambda: datetime.now(UTC).isoformat())

    @property
    def total(self) -> Decimal:
        return sum((i.subtotal for i in self.items), Decimal("0"))

    def to_item(self) -> dict:
        """Representación para DynamoDB (single-table: PK=ORDER#id)."""
        return {
            "pk": f"ORDER#{self.order_id}",
            "order_id": self.order_id,
            "customer_id": self.customer_id,
            "status": self.status,
            "created_at": self.created_at,
            "total": self.total,
            "items": [asdict(i) for i in self.items],
        }


def parse_order(payload: dict | None) -> Order:
    """Valida el cuerpo de POST /orders y construye un Order."""
    if not isinstance(payload, dict):
        raise ValidationError("El cuerpo debe ser un objeto JSON")

    customer_id = payload.get("customer_id")
    if not isinstance(customer_id, str) or not customer_id.strip():
        raise ValidationError("customer_id es obligatorio")

    raw_items = payload.get("items")
    if not isinstance(raw_items, list) or not raw_items:
        raise ValidationError("items debe ser una lista no vacía")
    if len(raw_items) > MAX_ITEMS:
        raise ValidationError(f"Máximo {MAX_ITEMS} ítems por pedido")

    items = []
    for idx, raw in enumerate(raw_items):
        if not isinstance(raw, dict):
            raise ValidationError(f"items[{idx}] debe ser un objeto")
        sku = raw.get("sku")
        qty = raw.get("quantity")
        if not isinstance(sku, str) or not sku:
            raise ValidationError(f"items[{idx}].sku es obligatorio")
        if not isinstance(qty, int) or isinstance(qty, bool) or qty <= 0:
            raise ValidationError(f"items[{idx}].quantity debe ser entero positivo")
        try:
            price = Decimal(str(raw.get("unit_price")))
        except (InvalidOperation, TypeError) as exc:
            raise ValidationError(f"items[{idx}].unit_price no es numérico") from exc
        if not price.is_finite() or price < 0:
            raise ValidationError(f"items[{idx}].unit_price debe ser >= 0")
        items.append(OrderItem(sku=sku, quantity=qty, unit_price=price))

    return Order(customer_id=customer_id.strip(), items=tuple(items))
