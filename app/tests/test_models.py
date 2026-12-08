from decimal import Decimal

import pytest

from orders.models import MAX_ITEMS, ValidationError, parse_order

VALID = {"customer_id": "c-1", "items": [{"sku": "A", "quantity": 2, "unit_price": "10.5"}]}


def test_parse_valid_order_computes_total():
    order = parse_order(VALID)
    assert order.total == Decimal("21.0")
    item = order.to_item()
    assert item["pk"] == f"ORDER#{order.order_id}"
    assert item["status"] == "CREATED"


@pytest.mark.parametrize(
    "payload",
    [
        None,
        [],
        {"items": VALID["items"]},
        {"customer_id": " ", "items": VALID["items"]},
        {"customer_id": "c", "items": []},
        {"customer_id": "c", "items": ["x"]},
        {"customer_id": "c", "items": [{"quantity": 1, "unit_price": 1}]},
        {"customer_id": "c", "items": [{"sku": "A", "quantity": 0, "unit_price": 1}]},
        {"customer_id": "c", "items": [{"sku": "A", "quantity": True, "unit_price": 1}]},
        {"customer_id": "c", "items": [{"sku": "A", "quantity": 1, "unit_price": "abc"}]},
        {"customer_id": "c", "items": [{"sku": "A", "quantity": 1, "unit_price": -1}]},
        {"customer_id": "c", "items": [{"sku": "A", "quantity": 1, "unit_price": "NaN"}]},
        {
            "customer_id": "c",
            "items": [{"sku": "A", "quantity": 1, "unit_price": 1}] * (MAX_ITEMS + 1),
        },
    ],
)
def test_parse_invalid_orders(payload):
    with pytest.raises(ValidationError):
        parse_order(payload)
