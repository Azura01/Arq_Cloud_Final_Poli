# ===========================================================================
# Identidades: una cuenta de servicio por componente (Entrega 2), sin llaves.
# Cada rol se otorga sobre el RECURSO concreto, no sobre el proyecto, salvo
# Firestore, que se acota con una condición IAM a la base de datos.
# Validado por: policies/ (OPA), Checkov y scripts/validar_iam.py.
# ===========================================================================
resource "google_service_account" "sa" {
  for_each     = toset(["api", "funcion", "push", "gateway"])
  account_id   = "academico-${each.key}${local.sufijo}"
  display_name = "academico-${each.key}${local.sufijo}"
  description  = "Identidad de ${each.key} (flujo de eventos financieros)"
}

# API -> solo PUBLICAR en su tópico.
resource "google_pubsub_topic_iam_member" "api_publisher" {
  topic  = google_pubsub_topic.eventos.id
  role   = "roles/pubsub.publisher"
  member = google_service_account.sa["api"].member
}

# Función -> lectura/escritura solo en su base de Firestore (condición IAM).
resource "google_project_iam_member" "funcion_firestore" {
  project = var.project_id
  role    = "roles/datastore.user"
  member  = google_service_account.sa["funcion"].member
  condition {
    title      = "solo-${local.nombres.firestore}"
    expression = "resource.name.startsWith(\"projects/${var.project_id}/databases/${local.nombres.firestore}\")"
  }
}

# Función -> leer SOLO el secreto de integridad.
resource "google_secret_manager_secret_iam_member" "funcion_secreto" {
  secret_id = google_secret_manager_secret.integridad.id
  role      = "roles/secretmanager.secretAccessor"
  member    = google_service_account.sa["funcion"].member
}

# Gateway -> invocar SOLO la API (en cada región).
resource "google_cloud_run_v2_service_iam_member" "gateway_invoca_api" {
  for_each = google_cloud_run_v2_service.api
  name     = each.value.name
  location = each.value.location
  role     = "roles/run.invoker"
  member   = google_service_account.sa["gateway"].member
}

# Identidad del push de Pub/Sub -> invocar SOLO la función.
resource "google_cloud_run_v2_service_iam_member" "push_invoca_funcion" {
  for_each = google_cloud_run_v2_service.funcion
  name     = each.value.name
  location = each.value.location
  role     = "roles/run.invoker"
  member   = google_service_account.sa["push"].member
}

# Agente de servicio de Pub/Sub: firmar el token OIDC del push, publicar en la
# DLQ y confirmar en la suscripción de origen (requisitos de dead-lettering).
locals {
  pubsub_agent = "serviceAccount:service-${data.google_project.this.number}@gcp-sa-pubsub.iam.gserviceaccount.com"
}

resource "google_service_account_iam_member" "pubsub_firma_token" {
  service_account_id = google_service_account.sa["push"].name
  role               = "roles/iam.serviceAccountTokenCreator"
  member             = local.pubsub_agent
}

resource "google_pubsub_topic_iam_member" "agente_publica_dlq" {
  topic  = google_pubsub_topic.dlq.id
  role   = "roles/pubsub.publisher"
  member = local.pubsub_agent
}

resource "google_pubsub_subscription_iam_member" "agente_ack_origen" {
  subscription = google_pubsub_subscription.funcion_push.id
  role         = "roles/pubsub.subscriber"
  member       = local.pubsub_agent
}
