# ===========================================================================
# Mensajería: tópico de eventos, DLQ y suscripciones (procesamiento + analítica).
# ===========================================================================
resource "google_pubsub_topic" "eventos" {
  name                       = local.nombres.topic
  message_retention_duration = "86400s" # permite reprocesar (seek) hasta 24 h
}

resource "google_pubsub_topic" "dlq" {
  name = local.nombres.dlq
}

# Suscripción de "estacionamiento" para revisar y reprocesar mensajes fallidos.
resource "google_pubsub_subscription" "dlq" {
  name                       = "${local.nombres.dlq}-sub"
  topic                      = google_pubsub_topic.dlq.id
  message_retention_duration = "604800s" # 7 días
  ack_deadline_seconds       = 60
  expiration_policy {
    ttl = ""
  }
}

# Entrega PUSH a la función, con reintentos y DLQ declarados como código.
# (Entrega 2: Eventarc creaba la suscripción y la DLQ se ajustaba con gcloud.)
resource "google_pubsub_subscription" "funcion_push" {
  name                 = "${local.nombres.funcion}-push"
  topic                = google_pubsub_topic.eventos.id
  ack_deadline_seconds = 60

  push_config {
    push_endpoint = google_cloud_run_v2_service.funcion[var.active_region].uri
    oidc_token {
      service_account_email = google_service_account.sa["push"].email
      audience              = google_cloud_run_v2_service.funcion[var.active_region].uri
    }
  }

  retry_policy {
    minimum_backoff = "10s"
    maximum_backoff = "60s"
  }

  dead_letter_policy {
    dead_letter_topic     = google_pubsub_topic.dlq.id
    max_delivery_attempts = 5
  }

  expiration_policy {
    ttl = ""
  }

  depends_on = [google_service_account_iam_member.pubsub_firma_token]
}

# Fan-out analítico (Entrega 2): el mismo evento llega al BigQuery de la Entrega 1.
data "google_bigquery_dataset" "entrega1" {
  count      = var.bq_dataset == "" ? 0 : 1
  dataset_id = var.bq_dataset
}

resource "google_bigquery_table" "eventos_raw" {
  count               = var.bq_dataset == "" ? 0 : 1
  dataset_id          = data.google_bigquery_dataset.entrega1[0].dataset_id
  table_id            = "academico_eventos_raw${replace(local.sufijo, "-", "_")}"
  deletion_protection = true
  time_partitioning {
    type  = "DAY"
    field = "publish_time"
  }
  schema = jsonencode([
    { name = "subscription_name", type = "STRING" },
    { name = "message_id", type = "STRING" },
    { name = "publish_time", type = "TIMESTAMP" },
    { name = "data", type = "STRING" },
    { name = "attributes", type = "STRING" },
  ])
}

resource "google_bigquery_table_iam_member" "agente_escribe_bq" {
  count      = var.bq_dataset == "" ? 0 : 1
  project    = var.project_id
  dataset_id = google_bigquery_table.eventos_raw[0].dataset_id
  table_id   = google_bigquery_table.eventos_raw[0].table_id
  role       = "roles/bigquery.dataEditor"
  member     = local.pubsub_agent
}

resource "google_pubsub_subscription" "bigquery" {
  count = var.bq_dataset == "" ? 0 : 1
  name  = "academico-eventos-bq${local.sufijo}"
  topic = google_pubsub_topic.eventos.id
  bigquery_config {
    table          = "${var.project_id}.${google_bigquery_table.eventos_raw[0].dataset_id}.${google_bigquery_table.eventos_raw[0].table_id}"
    write_metadata = true
  }
  depends_on = [google_bigquery_table_iam_member.agente_escribe_bq]
}
