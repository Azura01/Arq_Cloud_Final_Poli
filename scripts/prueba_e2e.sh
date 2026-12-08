#!/usr/bin/env bash
# Prueba de extremo a extremo contra el gateway desplegado (evoluciona
# scripts/60-prueba-e2e.sh de la Entrega 2). Uso:
#   GATEWAY_URL=https://... API_KEY=... API_URL=https://academico-api-...run.app scripts/prueba_e2e.sh
set -euo pipefail
: "${GATEWAY_URL:?}" "${API_KEY:?}"
ok=0; falla=0
check() { # descripción, esperado, obtenido
  if [[ "$2" == "$3" ]]; then echo "  OK    $1 -> $3"; ok=$((ok+1)); else echo "  FALLA $1 -> esperado $2, obtenido $3"; falla=$((falla+1)); fi
}
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
CLAVE=$(python3 -c 'import uuid;print(uuid.uuid4())')
VALIDO='{"tipo_evento":"TRANSACCION_REGISTRADA","monto":150000,"moneda":"COP"}'

echo "Prueba E2E contra $GATEWAY_URL"
check "health sin API key"                   200 "$(code "$GATEWAY_URL/health")"
check "evento válido"                        202 "$(code -X POST "$GATEWAY_URL/eventos" -H "x-api-key: $API_KEY" -H "Idempotency-Key: $CLAVE" -H 'Content-Type: application/json' -d "$VALIDO")"
check "reintento con la misma clave"         202 "$(code -X POST "$GATEWAY_URL/eventos" -H "x-api-key: $API_KEY" -H "Idempotency-Key: $CLAVE" -H 'Content-Type: application/json' -d "$VALIDO")"
check "evento inválido"                      400 "$(code -X POST "$GATEWAY_URL/eventos" -H "x-api-key: $API_KEY" -H 'Content-Type: application/json' -d '{"tipo_evento":"OTRO","monto":-1,"moneda":"EUR"}')"
check "sin API key"                          401 "$(code -X POST "$GATEWAY_URL/eventos" -H 'Content-Type: application/json' -d "$VALIDO")"
if [[ -n "${API_URL:-}" ]]; then
  check "Cloud Run directo sin token (IAM)"  403 "$(code "$API_URL/health")"
fi
echo "Resultado: $ok OK, $falla fallas (event_id duplicado esperado en logs: $CLAVE)"
[[ $falla -eq 0 ]]
