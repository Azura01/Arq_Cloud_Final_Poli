import io
import json
import sys
from types import SimpleNamespace

import pytest


class FakeLambda:
    def __init__(self, status_code, deps_ok=True):
        self.status_code, self.deps_ok, self.invoked = status_code, deps_ok, None

    def invoke(self, FunctionName, Payload):
        self.invoked = FunctionName
        body = {"status": "ok", "dependencies": {"dynamodb": "ok" if self.deps_ok else "fail"}}
        out = {"statusCode": self.status_code, "body": json.dumps(body)}
        return {"Payload": io.BytesIO(json.dumps(out).encode())}


class FakeCodeDeploy:
    def __init__(self):
        self.reported = None

    def get_deployment(self, deploymentId):
        return {"deploymentInfo": {"applicationName": "app", "revision": {"x": 1}}}

    def get_application_revision(self, applicationName, revision):
        spec = {"Resources": [{"fn": {"Properties": {"Name": "orders-api", "TargetVersion": "7"}}}]}
        return {"revision": {"appSpecContent": {"content": json.dumps(spec)}}}

    def put_lifecycle_event_hook_execution_status(self, **kwargs):
        self.reported = kwargs["status"]


@pytest.fixture
def hook(monkeypatch):
    import boto3

    monkeypatch.setattr(boto3, "client", lambda *_a, **_k: SimpleNamespace())
    sys.modules.pop("orders.pre_traffic_hook", None)
    from orders import pre_traffic_hook

    return pre_traffic_hook


@pytest.mark.parametrize(
    ("status_code", "deps_ok", "expected"),
    [(200, True, "Succeeded"), (500, True, "Failed"), (200, False, "Failed")],
)
def test_hook_reports_status(hook, status_code, deps_ok, expected):
    lam, cd = FakeLambda(status_code, deps_ok), FakeCodeDeploy()
    hook.lambda_client, hook.codedeploy = lam, cd
    hook.handler({"DeploymentId": "d-1", "LifecycleEventHookExecutionId": "h-1"}, None)
    assert lam.invoked == "orders-api:7"
    assert cd.reported == expected
