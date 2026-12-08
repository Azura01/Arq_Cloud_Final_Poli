#!/usr/bin/env python3
"""Valida las políticas IAM del plan de Terraform con IAM Access Analyzer.

Extrae cada documento de política del plan JSON y llama a
`accessanalyzer:ValidatePolicy`. Falla si aparece algún hallazgo de tipo
ERROR o SECURITY_WARNING (p. ej. PassRole sin condición, comodines peligrosos).

Uso: python scripts/validate_iam.py plan.json
"""

from __future__ import annotations

import json
import sys

POLICY_ATTRS = {
    "aws_iam_role_policy": ("policy", "IDENTITY_POLICY"),
    "aws_iam_policy": ("policy", "IDENTITY_POLICY"),
    "aws_iam_role": ("assume_role_policy", "RESOURCE_POLICY"),
}
BLOCKING = {"ERROR", "SECURITY_WARNING"}


def extract_policies(plan: dict) -> list[tuple[str, str, str]]:
    out = []
    for rc in plan.get("resource_changes", []):
        if rc["type"] not in POLICY_ATTRS or rc["change"]["actions"] == ["delete"]:
            continue
        attr, kind = POLICY_ATTRS[rc["type"]]
        doc = (rc["change"].get("after") or {}).get(attr)
        if isinstance(doc, str) and doc:
            out.append((rc["address"], kind, doc))
    return out


def main(path: str) -> int:
    import boto3

    client = boto3.client("accessanalyzer")
    with open(path, encoding="utf-8") as fh:
        policies = extract_policies(json.load(fh))

    blocking = 0
    for address, kind, doc in policies:
        findings = client.validate_policy(policyDocument=doc, policyType=kind)["findings"]
        for f in findings:
            level = f["findingType"]
            print(f"[{level}] {address}: {f['issueCode']} - {f['findingDetails']}")
            blocking += level in BLOCKING
        if not findings:
            print(f"[OK] {address}")

    print(f"\n{len(policies)} políticas analizadas, {blocking} hallazgos bloqueantes")
    return 1 if blocking else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
