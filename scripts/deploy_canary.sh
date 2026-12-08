#!/usr/bin/env bash
# Despliegue progresivo con AWS CodeDeploy sobre el alias 'live'.
# Uso: deploy_canary.sh <function> <alias> <target_version> <codedeploy_app> <group> <hook_arn>
# Sale con código != 0 si CodeDeploy hace rollback (alarma o hook fallido).
set -euo pipefail

FN="$1" ALIAS="$2" TARGET="$3" APP="$4" GROUP="$5" HOOK="$6"

CURRENT="$(aws lambda get-alias --function-name "$FN" --name "$ALIAS" --query FunctionVersion --output text)"
echo "Alias $ALIAS -> versión actual: $CURRENT | versión objetivo: $TARGET"

if [[ "$CURRENT" == "$TARGET" ]]; then
  echo "Sin cambios de código: no se requiere despliegue."
  exit 0
fi

APPSPEC="$(jq -nc --arg fn "$FN" --arg alias "$ALIAS" --arg cur "$CURRENT" --arg tgt "$TARGET" --arg hook "$HOOK" '{
  version: 0.0,
  Resources: [{ api: { Type: "AWS::Lambda::Function", Properties: {
    Name: $fn, Alias: $alias, CurrentVersion: $cur, TargetVersion: $tgt } } }],
  Hooks: [{ BeforeAllowTraffic: $hook }]
}')"

REVISION="$(jq -nc --arg c "$APPSPEC" '{revisionType:"AppSpecContent", appSpecContent:{content:$c}}')"

DEPLOYMENT_ID="$(aws deploy create-deployment \
  --application-name "$APP" --deployment-group-name "$GROUP" \
  --description "commit ${GITHUB_SHA:-local}" \
  --revision "$REVISION" --query deploymentId --output text)"

echo "Despliegue iniciado: $DEPLOYMENT_ID"
echo "deployment_id=$DEPLOYMENT_ID" >> "${GITHUB_OUTPUT:-/dev/null}"

# Seguimiento hasta estado terminal (máx. 30 min)
for _ in $(seq 1 180); do
  STATUS="$(aws deploy get-deployment --deployment-id "$DEPLOYMENT_ID" --query deploymentInfo.status --output text)"
  echo "$(date -u +%H:%M:%S) estado=$STATUS"
  case "$STATUS" in
    Succeeded) echo "Canary completado: 100 % del tráfico en v$TARGET"; exit 0 ;;
    Failed|Stopped)
      aws deploy get-deployment --deployment-id "$DEPLOYMENT_ID" \
        --query 'deploymentInfo.{error:errorInformation,rollback:rollbackInfo}' --output json
      echo "::error::Despliegue $STATUS. CodeDeploy restauró el tráfico a v$CURRENT."
      exit 1 ;;
  esac
  sleep 10
done
echo "::error::Timeout esperando el despliegue"; exit 1
