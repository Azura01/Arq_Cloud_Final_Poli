# Políticas como código (OPA/Rego) evaluadas con Conftest sobre el plan JSON:
#   terraform show -json tfplan > plan.json && conftest test plan.json -p policies
# "deny" bloquea el pipeline; "warn" queda como evidencia en el log.
package main

import rego.v1

roles_primitivos := {"roles/owner", "roles/editor", "roles/viewer"}

miembros_publicos := {"allUsers", "allAuthenticatedUsers"}

labels_obligatorios := {"entorno", "gestionado", "proyecto"}

recursos contains r if {
	some r in input.resource_changes
	not r.change.actions == ["delete"]
}

after(r) := r.change.after

es_iam(r) if endswith(r.type, "_iam_member")

es_iam(r) if endswith(r.type, "_iam_binding")

# ------------------------------------------------------------------ IAM ---
deny contains msg if {
	some r in recursos
	es_iam(r)
	after(r).role in roles_primitivos
	msg := sprintf("%s: rol primitivo %s prohibido (mínimo privilegio)", [r.address, after(r).role])
}

deny contains msg if {
	some r in recursos
	es_iam(r)
	some m in array.concat([object.get(after(r), "member", "")], object.get(after(r), "members", []))
	m in miembros_publicos
	msg := sprintf("%s: acceso público (%s) prohibido", [r.address, m])
}

deny contains msg if {
	some r in recursos
	r.type == "google_project_iam_member"
	startswith(after(r).member, "serviceAccount:academico-")
	count(object.get(after(r), "condition", [])) == 0
	msg := sprintf("%s: un rol a nivel de proyecto para una cuenta de runtime exige condición IAM", [r.address])
}

# ------------------------------------------------------------ Cloud Run ---
deny contains msg if {
	some r in recursos
	r.type == "google_cloud_run_v2_service"
	not after(r).template[0].scaling[0].max_instance_count > 0
	msg := sprintf("%s: falta max_instance_count (techo de costo y de presión sobre dependencias)", [r.address])
}

deny contains msg if {
	some r in recursos
	r.type == "google_cloud_run_v2_service"
	sa := object.get(after(r).template[0], "service_account", "")
	not startswith(sa, "academico-")
	msg := sprintf("%s: debe usar su propia cuenta de servicio, no la predeterminada de Compute", [r.address])
}

deny contains msg if {
	some r in recursos
	r.type == "google_cloud_run_v2_service"
	contains(after(r).name, "funcion")
	after(r).ingress == "INGRESS_TRAFFIC_ALL"
	msg := sprintf("%s: la función solo debe aceptar tráfico interno (Pub/Sub)", [r.address])
}

deny contains msg if {
	some r in recursos
	r.type == "google_cloud_run_v2_service"
	some c in after(r).template[0].containers
	some e in object.get(c, "env", [])
	regex.match(`(?i)(clave|secret|password|token|api_?key)`, e.name)
	object.get(e, "value", "") != ""
	msg := sprintf("%s: la variable %s parece un secreto en claro; use value_source.secret_key_ref", [r.address, e.name])
}

warn contains msg if {
	some r in recursos
	r.type == "google_cloud_run_v2_service"
	after(r).labels.entorno == "prod"
	contains(after(r).name, "api")
	after(r).template[0].scaling[0].min_instance_count == 0
	msg := sprintf("%s: min_instance_count = 0 en prod implica cold starts visibles para el cliente", [r.address])
}

# ------------------------------------------------------------- Pub/Sub ---
deny contains msg if {
	some r in recursos
	r.type == "google_pubsub_subscription"
	count(object.get(after(r), "push_config", [])) > 0
	count(object.get(after(r), "dead_letter_policy", [])) == 0
	msg := sprintf("%s: una suscripción de procesamiento requiere dead_letter_policy", [r.address])
}

deny contains msg if {
	some r in recursos
	r.type == "google_pubsub_subscription"
	count(object.get(after(r), "push_config", [])) > 0
	count(object.get(after(r).push_config[0], "oidc_token", [])) == 0
	msg := sprintf("%s: el push debe autenticarse con token OIDC", [r.address])
}

# --------------------------------------------------------------- Datos ---
deny contains msg if {
	some r in recursos
	r.type == "google_firestore_database"
	after(r).point_in_time_recovery_enablement != "POINT_IN_TIME_RECOVERY_ENABLED"
	msg := sprintf("%s: Firestore requiere PITR", [r.address])
}

deny contains msg if {
	some r in recursos
	r.type == "google_firestore_database"
	not endswith(after(r).name, "-dev")
	after(r).delete_protection_state != "DELETE_PROTECTION_ENABLED"
	msg := sprintf("%s: la base de prod requiere protección contra borrado", [r.address])
}

deny contains msg if {
	some r in recursos
	r.type == "google_artifact_registry_repository"
	not after(r).docker_config[0].immutable_tags
	msg := sprintf("%s: las etiquetas de imagen deben ser inmutables", [r.address])
}

# ------------------------------------------------------------ Gobierno ---
deny contains msg if {
	some r in recursos
	labels := object.get(after(r), "terraform_labels", null)
	is_object(labels)
	faltan := labels_obligatorios - {k | some k, _ in labels}
	count(faltan) > 0
	msg := sprintf("%s: faltan labels obligatorios %v", [r.address, faltan])
}
