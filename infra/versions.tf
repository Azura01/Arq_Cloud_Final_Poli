terraform {
  required_version = ">= 1.6.0"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
    google-beta = {
      source  = "hashicorp/google-beta"
      version = "~> 6.0"
    }
  }

  # Estado remoto en GCS (bucket creado por infra/bootstrap). El prefijo por
  # entorno se pasa con -backend-config (ver envs/<env>.backend.hcl).
  backend "gcs" {}
}
