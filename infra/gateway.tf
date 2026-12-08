# ===========================================================================
# API Gateway (Entrega 2): API key + cuota por consumidor + token OIDC hacia
# Cloud Run. Un gateway por región, cada uno apuntando a su API regional.
# ===========================================================================
resource "google_api_gateway_api" "api" {
  provider = google-beta
  api_id   = local.nombres.api_gw
}

resource "google_api_gateway_api_config" "config" {
  provider      = google-beta
  for_each      = google_cloud_run_v2_service.api
  api           = google_api_gateway_api.api.api_id
  api_config_id = "cfg-${each.key}-${substr(sha1("${file("${path.module}/../gateway/openapi.yaml")}${each.value.uri}"), 0, 8)}"

  openapi_documents {
    document {
      path     = "openapi.yaml"
      contents = base64encode(replace(file("${path.module}/../gateway/openapi.yaml"), "BACKEND_URL", each.value.uri))
    }
  }

  gateway_config {
    backend_config {
      google_service_account = google_service_account.sa["gateway"].email
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "google_api_gateway_gateway" "gw" {
  provider   = google-beta
  for_each   = google_api_gateway_api_config.config
  region     = each.key
  gateway_id = "${local.nombres.gateway}-${each.key}"
  api_config = each.value.id
}
