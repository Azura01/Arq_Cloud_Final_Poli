from orders.models import Order


class InMemoryRepository:
    def __init__(self, fail: bool = False) -> None:
        self.items: dict[str, dict] = {}
        self.fail = fail

    def save(self, order: Order) -> None:
        if self.fail:
            raise RuntimeError("DynamoDB no disponible")
        self.items[order.order_id] = order.to_item()

    def get(self, order_id: str):
        return self.items.get(order_id)

    def ping(self) -> bool:
        return not self.fail


class FakeTable:
    def __init__(self) -> None:
        self.calls: list[tuple[str, dict]] = []

    def put_item(self, **kwargs):
        self.calls.append(("put_item", kwargs))

    def get_item(self, **kwargs):
        self.calls.append(("get_item", kwargs))
        return {"Item": {"pk": kwargs["Key"]["pk"]}}
