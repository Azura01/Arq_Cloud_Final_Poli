#!/usr/bin/env bash
# Smoke test post-despliegue: health profundo + flujo crear/consultar pedido.
set -euo pipefail
BASE="${1%/}"
echo "Smoke test contra $BASE"

curl -fsS --retry 5 --retry-all-errors --retry-delay 3 "$BASE/health?deep=true" | tee /dev/stderr | jq -e '.status=="ok" and .dependencies.dynamodb=="ok"' >/dev/null

ORDER="$(curl -fsS -X POST "$BASE/orders" -H 'Content-Type: application/json' \
  -d '{"customer_id":"smoke-test","items":[{"sku":"SKU-1","quantity":2,"unit_price":"9.99"}]}')"
ID="$(jq -er .order_id <<<"$ORDER")"
curl -fsS "$BASE/orders/$ID" | jq -e --arg id "$ID" '.order_id==$id and .total==19.98' >/dev/null

CODE="$(curl -s -o /dev/null -w '%{http_code}' -X POST "$BASE/orders" -H 'Content-Type: application/json' -d '{}')"
[[ "$CODE" == "400" ]] || { echo "Se esperaba 400 y se obtuvo $CODE"; exit 1; }

echo "Smoke test OK (pedido $ID)"
