import json
from dataclasses import dataclass

import pytest
from fakes import FakeTable, InMemoryRepository

from orders import handler
from orders.repository import DynamoOrderRepository


@dataclass
class Ctx:
    function_name: str = "orders-api"
    memory_limit_in_mb: int = 256
    invoked_function_arn: str = "arn:aws:lambda:us-east-1:123456789012:function:orders-api:live"
    aws_request_id: str = "req-1"


def event(method: str, path: str, body=None, qs=None) -> dict:
    return {
        "resource": "/{proxy+}",
        "path": path,
        "httpMethod": method,
        "headers": {"Content-Type": "application/json"},
        "queryStringParameters": qs,
        "requestContext": {"requestId": "corr-123", "stage": "test"},
        "body": json.dumps(body) if body is not None else None,
        "isBase64Encoded": False,
    }


@pytest.fixture
def repo():
    r = InMemoryRepository()
    handler.set_repository(r)
    yield r
    handler.set_repository(None)


def call(ev):
    resp = handler.lambda_handler(ev, Ctx())
    return resp["statusCode"], json.loads(resp["body"])


def test_health(repo):
    status, body = call(event("GET", "/health"))
    assert status == 200 and body["status"] == "ok"


def test_deep_health_checks_dynamodb(repo):
    status, body = call(event("GET", "/health", qs={"deep": "true"}))
    assert status == 200 and body["dependencies"]["dynamodb"] == "ok"


def test_create_and_get_order(repo):
    payload = {"customer_id": "c-9", "items": [{"sku": "X", "quantity": 3, "unit_price": 2}]}
    status, created = call(event("POST", "/orders", payload))
    assert status == 201 and created["total"] == 6.0

    status, fetched = call(event("GET", f"/orders/{created['order_id']}"))
    assert status == 200 and fetched["customer_id"] == "c-9"


def test_create_order_validation_error(repo):
    status, body = call(event("POST", "/orders", {"customer_id": "c"}))
    assert status == 400 and body["error"] == "validation_error"


def test_get_missing_order_returns_404(repo):
    status, body = call(event("GET", "/orders/does-not-exist"))
    assert status == 404


def test_unexpected_error_returns_500():
    handler.set_repository(InMemoryRepository(fail=True))
    try:
        payload = {"customer_id": "c", "items": [{"sku": "X", "quantity": 1, "unit_price": 1}]}
        status, body = call(event("POST", "/orders", payload))
        assert status == 500 and body == {"error": "internal_error"}
    finally:
        handler.set_repository(None)


def test_dynamo_repository_uses_conditional_put():
    table = FakeTable()
    repo = DynamoOrderRepository(table=table)
    from orders.models import parse_order

    order = parse_order(
        {"customer_id": "c", "items": [{"sku": "A", "quantity": 1, "unit_price": 1}]}
    )
    repo.save(order)
    assert table.calls[0][1]["ConditionExpression"] == "attribute_not_exists(pk)"
    assert repo.get(order.order_id)["pk"] == f"ORDER#{order.order_id}"
    assert repo.ping() is True
