# Pruebas de arquitectura (terraform test) con proveedores simulados:
# verifican garantías de HA, resiliencia, seguridad y observabilidad SIN
# credenciales de GCP. Ejecutar desde infra/:  terraform test

mock_provider "google" {
  mock_data "google_project" {
    defaults = { number = "123456789012" }
  }
}

mock_provider "google-beta" {}

run "prod_alta_disponibilidad" {
  command = plan
  variables {
    environment             = "prod"
    enable_secondary_region = true
    enable_global_lb        = true
    api_scaling             = { min = 1, max = 10, concurrency = 20 }
  }

  assert {
    condition     = length(google_cloud_run_v2_service.api) == 2 && length(google_cloud_run_v2_service.funcion) == 2
    error_message = "Prod debe desplegar API y función en dos regiones"
  }
  assert {
    condition     = length(google_api_gateway_gateway.gw) == 2 && length(google_compute_region_network_endpoint_group.gw) == 2
    error_message = "Un gateway y un NEG serverless por región detrás del balanceador global"
  }
  assert {
    condition     = google_firestore_database.eventos.location_id == "nam5"
    error_message = "Firestore debe ser multirregional (nam5)"
  }
  assert {
    condition     = google_firestore_database.eventos.point_in_time_recovery_enablement == "POINT_IN_TIME_RECOVERY_ENABLED" && google_firestore_database.eventos.delete_protection_state == "DELETE_PROTECTION_ENABLED"
    error_message = "PITR y protección contra borrado obligatorios en prod"
  }
  assert {
    condition     = length(google_firestore_backup_schedule.semanal) == 1
    error_message = "Prod requiere respaldo semanal además del diario"
  }
  assert {
    condition     = google_cloud_run_v2_service.api["us-central1"].template[0].scaling[0].min_instance_count == 1
    error_message = "Prod mantiene una instancia caliente (sin cold start)"
  }
  assert {
    condition     = google_compute_security_policy.armor[0].adaptive_protection_config[0].layer_7_ddos_defense_config[0].enable
    error_message = "Cloud Armor con protección adaptativa L7"
  }
}

run "resiliencia_y_seguridad" {
  command = plan
  variables {
    environment = "prod"
  }

  assert {
    condition     = google_pubsub_subscription.funcion_push.dead_letter_policy[0].max_delivery_attempts == 5
    error_message = "DLQ tras 5 intentos (Entrega 2)"
  }
  assert {
    condition     = google_pubsub_subscription.funcion_push.retry_policy[0].minimum_backoff == "10s" && google_pubsub_subscription.funcion_push.retry_policy[0].maximum_backoff == "60s"
    error_message = "Backoff exponencial 10-60 s (Entrega 2)"
  }
  assert {
    condition     = google_cloud_run_v2_service.funcion["us-central1"].ingress == "INGRESS_TRAFFIC_INTERNAL_ONLY"
    error_message = "La función no debe ser alcanzable desde Internet"
  }
  assert {
    condition     = length(google_project_iam_member.funcion_firestore.condition) == 1
    error_message = "El acceso a Firestore debe estar acotado con condición IAM"
  }
  assert {
    condition     = google_artifact_registry_repository.imagenes.docker_config[0].immutable_tags
    error_message = "Etiquetas de imagen inmutables"
  }
}

run "observabilidad_slo" {
  command = plan
  variables {
    environment = "prod"
  }

  assert {
    condition     = google_monitoring_slo.disponibilidad.goal == 0.999
    error_message = "SLO de disponibilidad 99,9 %"
  }
  assert {
    condition     = google_monitoring_slo.latencia["p95"].goal == 0.95 && google_monitoring_slo.latencia["p99"].goal == 0.99
    error_message = "SLO de latencia p95 y p99"
  }
  assert {
    condition     = google_monitoring_alert_policy.burn_rate["rapido"].combiner == "AND" && length(google_monitoring_alert_policy.burn_rate) == 2
    error_message = "Burn rate multiventana (rápido y lento, larga AND corta)"
  }
  assert {
    condition     = length(google_logging_metric.estado) == 3
    error_message = "Métricas CREATED/DUPLICATE/INVALID (Entrega 2)"
  }
  assert {
    condition     = length(google_monitoring_alert_policy.uptime) == length(google_api_gateway_gateway.gw) && alltrue([for a in google_monitoring_alert_policy.uptime : a.severity == "CRITICAL"])
    error_message = "Alerta de uptime crítica por cada región"
  }
}

run "dev_economico" {
  command = plan
  variables {
    environment = "dev"
  }

  assert {
    condition     = length(google_cloud_run_v2_service.api) == 1 && length(google_compute_security_policy.armor) == 0
    error_message = "Dev: una región y sin balanceador global (costo)"
  }
  assert {
    condition     = google_cloud_run_v2_service.api["us-central1"].name == "academico-api-dev"
    error_message = "Dev usa sufijo -dev; prod conserva los nombres de la Entrega 2"
  }
}

run "entorno_invalido_rechazado" {
  command = plan
  variables {
    environment = "qa"
  }
  expect_failures = [var.environment]
}
