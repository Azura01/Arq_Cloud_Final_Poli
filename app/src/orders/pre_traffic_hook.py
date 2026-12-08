"""Hook BeforeAllowTraffic de CodeDeploy.

Invoca directamente la NUEVA versión de la función (antes de que reciba tráfico
real) con un evento sintético de /health?deep=true. Si falla, CodeDeploy aborta
el despliegue y el alias 'live' nunca apunta a la versión defectuosa.
"""

from __future__ import annotations

import json

import boto3

lambda_client = boto3.client("lambda")
codedeploy = boto3.client("codedeploy")


def _synthetic_health_event() -> dict:
    return {
        "resource": "/{proxy+}",
        "path": "/health",
        "httpMethod": "GET",
        "headers": {"X-Correlation-Id": "codedeploy-pre-traffic"},
        "queryStringParameters": {"deep": "true"},
        "requestContext": {"requestId": "codedeploy-pre-traffic", "stage": "hook"},
        "body": None,
        "isBase64Encoded": False,
    }


def handler(event: dict, _context: object) -> None:
    deployment_id = event["DeploymentId"]
    hook_id = event["LifecycleEventHookExecutionId"]
    target = _target_version(deployment_id)

    status = "Failed"
    try:
        resp = lambda_client.invoke(
            FunctionName=target, Payload=json.dumps(_synthetic_health_event()).encode()
        )
        payload = json.loads(resp["Payload"].read())
        body = json.loads(payload.get("body") or "{}")
        ok = (
            payload.get("statusCode") == 200
            and body.get("dependencies", {}).get("dynamodb") == "ok"
        )
        status = "Succeeded" if ok else "Failed"
        print(json.dumps({"target": target, "status": status, "response": payload}))
    finally:
        codedeploy.put_lifecycle_event_hook_execution_status(
            deploymentId=deployment_id, lifecycleEventHookExecutionId=hook_id, status=status
        )


def _target_version(deployment_id: str) -> str:
    """Obtiene la versión destino del AppSpec del despliegue en curso."""
    dep = codedeploy.get_deployment(deploymentId=deployment_id)["deploymentInfo"]
    rev = codedeploy.get_application_revision(
        applicationName=dep["applicationName"], revision=dep["revision"]
    )["revision"]["appSpecContent"]["content"]
    spec = json.loads(rev)
    props = next(iter(spec["Resources"][0].values()))["Properties"]
    return f"{props['Name']}:{props['TargetVersion']}"
