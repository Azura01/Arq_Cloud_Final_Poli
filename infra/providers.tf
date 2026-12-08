locals {
  # prod conserva los nombres de la Entrega 2; dev agrega el sufijo -dev.
  sufijo = var.environment == "prod" ? "" : "-dev"

  regiones = var.enable_secondary_region ? [var.region, var.secondary_region] : [var.region]

  labels = {
    proyecto    = "plataforma-apis-financieras"
    componente  = "flujo-eventos"
    entorno     = var.environment
    gestionado  = "terraform"
    repositorio = "arq-cloud-final-poli"
  }

  nombres = {
    api       = "academico-api${local.sufijo}"
    funcion   = "academico-funcion${local.sufijo}"
    topic     = "academico-eventos-financieros${local.sufijo}"
    dlq       = "academico-eventos-dlq${local.sufijo}"
    firestore = "academico-eventos-mr${local.sufijo}"
    gateway   = "academico-gateway${local.sufijo}"
    api_gw    = "academico-finanzas${local.sufijo}"
  }
}

provider "google" {
  project        = var.project_id
  region         = var.region
  default_labels = local.labels
}

provider "google-beta" {
  project        = var.project_id
  region         = var.region
  default_labels = local.labels
}

data "google_project" "this" {}
