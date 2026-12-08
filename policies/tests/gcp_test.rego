package main

import rego.v1

lbl := {"entorno": "prod", "gestionado": "terraform", "proyecto": "plataforma-apis-financieras"}

plan(rs) := {"resource_changes": rs}

rc(type, name, after) := {"address": sprintf("%s.%s", [type, name]), "type": type, "change": {"actions": ["create"], "after": after}}

run_svc(name, ingress, sa, maxi, envs) := rc("google_cloud_run_v2_service", name, {
	"name": name, "ingress": ingress, "labels": lbl, "terraform_labels": lbl,
	"template": [{"service_account": sa, "scaling": [{"min_instance_count": 1, "max_instance_count": maxi}], "containers": [{"env": envs}]}],
})

test_rol_owner_rechazado if {
	some m in deny with input as plan([rc("google_project_iam_member", "x", {"role": "roles/editor", "member": "serviceAccount:x@p.iam.gserviceaccount.com"})])
	contains(m, "primitivo")
}

test_acceso_publico_rechazado if {
	some m in deny with input as plan([rc("google_cloud_run_v2_service_iam_member", "x", {"role": "roles/run.invoker", "member": "allUsers"})])
	contains(m, "público")
}

test_rol_proyecto_sin_condicion_rechazado if {
	some m in deny with input as plan([rc("google_project_iam_member", "x", {"role": "roles/datastore.user", "member": "serviceAccount:academico-funcion@p.iam.gserviceaccount.com"})])
	contains(m, "condición")
}

test_rol_con_condicion_permitido if {
	count(deny) == 0 with input as plan([rc("google_project_iam_member", "x", {"role": "roles/datastore.user", "member": "serviceAccount:academico-funcion@p.iam.gserviceaccount.com", "condition": [{"expression": "true"}]})])
}

test_funcion_publica_rechazada if {
	some m in deny with input as plan([run_svc("academico-funcion", "INGRESS_TRAFFIC_ALL", "academico-funcion@p", 5, [])])
	contains(m, "interno")
}

test_servicio_sin_cuenta_propia_rechazado if {
	some m in deny with input as plan([run_svc("academico-api", "INGRESS_TRAFFIC_ALL", "", 5, [])])
	contains(m, "cuenta de servicio")
}

test_secreto_en_claro_rechazado if {
	some m in deny with input as plan([run_svc("academico-funcion", "INGRESS_TRAFFIC_INTERNAL_ONLY", "academico-funcion@p", 5, [{"name": "CLAVE_INTEGRIDAD", "value": "abc123"}])])
	contains(m, "secreto")
}

test_servicio_correcto_permitido if {
	count(deny) == 0 with input as plan([run_svc("academico-funcion", "INGRESS_TRAFFIC_INTERNAL_ONLY", "academico-funcion@p", 5, [{"name": "CLAVE_INTEGRIDAD", "value_source": [{}]}])])
}

test_push_sin_dlq_rechazado if {
	some m in deny with input as plan([rc("google_pubsub_subscription", "x", {"push_config": [{"oidc_token": [{}]}], "terraform_labels": lbl})])
	contains(m, "dead_letter")
}

test_firestore_sin_pitr_rechazado if {
	some m in deny with input as plan([rc("google_firestore_database", "x", {"name": "academico-eventos-mr", "point_in_time_recovery_enablement": "POINT_IN_TIME_RECOVERY_DISABLED", "delete_protection_state": "DELETE_PROTECTION_ENABLED"})])
	contains(m, "PITR")
}

test_labels_faltantes_rechazados if {
	some m in deny with input as plan([rc("google_pubsub_topic", "x", {"terraform_labels": {"entorno": "dev"}})])
	contains(m, "labels")
}

test_api_prod_sin_instancia_caliente_advierte if {
	svc := rc("google_cloud_run_v2_service", "api", {
		"name": "academico-api", "ingress": "INGRESS_TRAFFIC_ALL", "labels": lbl, "terraform_labels": lbl,
		"template": [{"service_account": "academico-api@p", "scaling": [{"min_instance_count": 0, "max_instance_count": 4}], "containers": [{}]}],
	})
	count(warn) == 1 with input as plan([svc])
}
