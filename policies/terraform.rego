# Políticas como código (OPA/Rego) evaluadas con Conftest sobre el plan JSON:
#   terraform show -json tfplan > plan.json && conftest test plan.json -p policies
# Un "deny" bloquea el pipeline; un "warn" queda como evidencia en el log.
package main

import rego.v1

required_tags := {"Project", "Environment", "ManagedBy"}

# Acciones que AWS no permite acotar por recurso (Resource "*" legítimo).
resourceless_actions := {"xray:PutTraceSegments", "xray:PutTelemetryRecords"}

resources contains r if {
	some r in input.resource_changes
	not r.change.actions == ["delete"]
}

after(r) := r.change.after

# ---------------------------------------------------------------- IAM ------
iam_statements contains [r.address, s] if {
	some r in resources
	r.type in {"aws_iam_role_policy", "aws_iam_policy"}
	is_string(after(r).policy)
	doc := json.unmarshal(after(r).policy)
	some s in as_array(doc.Statement)
	s.Effect == "Allow"
}

as_array(x) := x if is_array(x)

as_array(x) := [x] if not is_array(x)

deny contains msg if {
	some [addr, s] in iam_statements
	some a in as_array(s.Action)
	a == "*"
	msg := sprintf("%s: Action '*' viola mínimo privilegio", [addr])
}

deny contains msg if {
	some [addr, s] in iam_statements
	some a in as_array(s.Action)
	endswith(a, ":*")
	msg := sprintf("%s: comodín de servicio '%s' no permitido", [addr, a])
}

deny contains msg if {
	some [addr, s] in iam_statements
	"*" in as_array(s.Resource)
	some a in as_array(s.Action)
	not a in resourceless_actions
	msg := sprintf("%s: Resource '*' sólo se permite para %v (acción: %s)", [addr, resourceless_actions, a])
}

# ---------------------------------------------------------- Datos -----------
deny contains msg if {
	some r in resources
	r.type == "aws_dynamodb_table"
	not after(r).point_in_time_recovery[0].enabled
	msg := sprintf("%s: DynamoDB debe tener PITR habilitado (RPO)", [r.address])
}

deny contains msg if {
	some r in resources
	r.type == "aws_dynamodb_table"
	not after(r).server_side_encryption[0].enabled
	msg := sprintf("%s: DynamoDB debe cifrarse con KMS (CMK)", [r.address])
}

deny contains msg if {
	some r in resources
	r.type == "aws_dynamodb_table"
	after(r).tags_all.Environment == "prod"
	not after(r).deletion_protection_enabled
	msg := sprintf("%s: en prod la tabla requiere deletion protection", [r.address])
}

# -------------------------------------------------------- Cómputo -----------
deny contains msg if {
	some r in resources
	r.type == "aws_lambda_function"
	after(r).tracing_config[0].mode != "Active"
	msg := sprintf("%s: Lambda requiere trazas X-Ray activas", [r.address])
}

deny contains msg if {
	some r in resources
	r.type == "aws_lambda_function"
	not after(r).reserved_concurrent_executions > 0
	msg := sprintf("%s: Lambda requiere concurrencia reservada (blast radius)", [r.address])
}

deny contains msg if {
	some r in resources
	r.type == "aws_lambda_function"
	some k, v in object.get(after(r), ["environment", 0, "variables"], {})
	regex.match(`(?i)(password|secret|token|api_?key)$`, k)
	not startswith(v, "arn:")
	msg := sprintf("%s: variable '%s' parece un secreto en claro; use Secrets Manager", [r.address, k])
}

# ------------------------------------------------- Observabilidad -----------
deny contains msg if {
	some r in resources
	r.type == "aws_cloudwatch_log_group"
	not after(r).retention_in_days > 0
	msg := sprintf("%s: log group sin retención definida", [r.address])
}

deny contains msg if {
	some r in resources
	r.type == "aws_api_gateway_stage"
	not after(r).xray_tracing_enabled
	msg := sprintf("%s: stage sin trazas X-Ray", [r.address])
}

deny contains msg if {
	some r in resources
	r.type == "aws_api_gateway_stage"
	count(object.get(after(r), "access_log_settings", [])) == 0
	msg := sprintf("%s: stage sin access logs", [r.address])
}

# ---------------------------------------------------------- Release ---------
deny contains msg if {
	some r in resources
	r.type == "aws_codedeploy_deployment_group"
	not after(r).auto_rollback_configuration[0].enabled
	msg := sprintf("%s: el deployment group debe tener rollback automático", [r.address])
}

deny contains msg if {
	some r in resources
	r.type == "aws_codedeploy_deployment_group"
	count(after(r).alarm_configuration[0].alarms) == 0
	msg := sprintf("%s: el deployment group debe vigilar alarmas", [r.address])
}

warn contains msg if {
	some r in resources
	r.type == "aws_codedeploy_deployment_group"
	after(r).tags_all.Environment == "prod"
	contains(after(r).deployment_config_name, "AllAtOnce")
	msg := sprintf("%s: AllAtOnce en prod elimina la protección canary", [r.address])
}

# ------------------------------------------------------- Gobierno -----------
taggable(r) if {
	is_object(after(r).tags_all)
}

deny contains msg if {
	some r in resources
	taggable(r)
	missing := required_tags - {k | some k, _ in after(r).tags_all}
	count(missing) > 0
	msg := sprintf("%s: faltan tags obligatorios %v", [r.address, missing])
}
