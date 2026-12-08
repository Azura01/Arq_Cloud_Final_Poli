# ===========================================================================
# Bootstrap (se aplica UNA vez, desde Cloud Shell, con un usuario administrador):
#  * Bucket GCS para el estado remoto de Terraform (versionado).
#  * Workload Identity Federation para GitHub Actions: el pipeline obtiene
#    credenciales temporales; no existe ninguna llave de cuenta de servicio.
#  * Dos identidades del pipeline:
#      - academico-ci-plan   : solo lectura (pull requests).
#      - academico-ci-deploy : despliegue, solo desde los environments dev/prod.
# ===========================================================================
terraform {
  required_version = ">= 1.6.0"
  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 6.0"
    }
  }
}

variable "project_id" {
  type    = string
  default = "transglobal-gcp-pr"
}

variable "region" {
  type    = string
  default = "us-central1"
}

variable "github_repository" {
  type    = string
  default = "Azura01/Arq_Cloud_Final_Poli"
}

provider "google" {
  project = var.project_id
  region  = var.region
}

# ---------------- Estado remoto --------------------------------------------
resource "google_storage_bucket" "tfstate" {
  name                        = "${var.project_id}-tfstate"
  location                    = "US" # multirregión: el estado sobrevive a la pérdida de una región
  uniform_bucket_level_access = true
  public_access_prevention    = "enforced"
  force_destroy               = false

  versioning {
    enabled = true
  }

  lifecycle_rule {
    condition {
      num_newer_versions = 20
    }
    action {
      type = "Delete"
    }
  }
  #checkov:skip=CKV_GCP_62:Access logs del bucket de estado delegados a Cloud Audit Logs (Data Access)
}

# ---------------- Workload Identity Federation ---------------------------
resource "google_iam_workload_identity_pool" "github" {
  workload_identity_pool_id = "github-actions"
  display_name              = "GitHub Actions"
}

resource "google_iam_workload_identity_pool_provider" "github" {
  workload_identity_pool_id          = google_iam_workload_identity_pool.github.workload_identity_pool_id
  workload_identity_pool_provider_id = "github-oidc"
  display_name                       = "GitHub OIDC"

  attribute_mapping = {
    "google.subject"        = "assertion.sub"
    "attribute.repository"  = "assertion.repository"
    "attribute.environment" = "assertion.environment"
    "attribute.ref"         = "assertion.ref"
  }

  # Solo tokens de ESTE repositorio y de jobs que corren en un environment
  # (dev/prod): un fork, otra rama sin environment u otro repo no obtienen
  # credenciales aunque compartan el proveedor OIDC de GitHub.
  attribute_condition = "assertion.sub == 'repo:Azura01/Arq_Cloud_Final_Poli:environment:prod' || assertion.sub == 'repo:Azura01/Arq_Cloud_Final_Poli:environment:dev'"

  oidc {
    issuer_uri = "https://token.actions.githubusercontent.com"
  }
}

locals {
  pool = google_iam_workload_identity_pool.github.name
}

# ---------------- Identidad de PLAN (solo lectura) --------------------------
resource "google_service_account" "plan" {
  account_id   = "academico-ci-plan"
  display_name = "Pipeline: terraform plan (solo lectura)"
}

resource "google_service_account_iam_member" "plan_wif" {
  service_account_id = google_service_account.plan.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${local.pool}/attribute.repository/${var.github_repository}"
}

resource "google_project_iam_member" "plan" {
  for_each = toset([
    "roles/iam.securityReviewer", "roles/run.viewer", "roles/pubsub.viewer", "roles/datastore.viewer",
    "roles/secretmanager.viewer", "roles/apigateway.viewer", "roles/monitoring.viewer",
    "roles/logging.viewer", "roles/artifactregistry.reader", "roles/bigquery.metadataViewer",
    "roles/compute.viewer", "roles/iam.serviceAccountViewer",
  ])
  project = var.project_id
  role    = each.value
  member  = google_service_account.plan.member
}

# ---------------- Identidad de DEPLOY --------------------------------------
resource "google_service_account" "deploy" {
  account_id   = "academico-ci-deploy"
  display_name = "Pipeline: despliegue (environments dev/prod)"
}

# Solo los jobs que corren en un environment protegido de GitHub pueden
# suplantar esta cuenta (prod exige aprobación manual de un revisor).
resource "google_service_account_iam_member" "deploy_wif" {
  for_each           = toset(["dev", "prod"])
  service_account_id = google_service_account.deploy.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principalSet://iam.googleapis.com/${local.pool}/attribute.environment/${each.value}"
}

resource "google_project_iam_member" "deploy" {
  #checkov:skip=CKV_GCP_49:serviceAccountAdmin requerido para crear las 4 cuentas de runtime; la cuenta de deploy no tiene llaves y solo se usa vía WIF desde environments protegidos
  for_each = toset([
    "roles/run.admin", "roles/pubsub.admin", "roles/datastore.owner", "roles/secretmanager.admin",
    "roles/apigateway.admin", "roles/monitoring.editor", "roles/logging.configWriter",
    "roles/artifactregistry.writer", "roles/artifactregistry.admin", "roles/bigquery.dataOwner",
    "roles/compute.loadBalancerAdmin", "roles/compute.securityAdmin", "roles/iam.serviceAccountAdmin",
    "roles/serviceusage.serviceUsageConsumer",
  ])
  project = var.project_id
  role    = each.value
  member  = google_service_account.deploy.member
}

# Puede otorgar roles en el proyecto, pero SOLO los que usa el flujo de eventos
# (condición IAM sobre los roles modificados): nunca owner/editor ni roles de IAM.
resource "google_project_iam_member" "deploy_iam_acotado" {
  #checkov:skip=CKV_GCP_49:Rol acotado por condición IAM: solo puede conceder roles/datastore.user
  project = var.project_id
  role    = "roles/resourcemanager.projectIamAdmin"
  member  = google_service_account.deploy.member
  condition {
    title       = "solo-roles-del-flujo"
    description = "Limita los roles que el pipeline puede conceder"
    expression  = "api.getAttribute('iam.googleapis.com/modifiedGrantsByRole', []).hasOnly(['roles/datastore.user'])"
  }
}

# Puede asignar (actAs) solo las cuentas de runtime del flujo.
resource "google_project_iam_member" "deploy_act_as" {
  #checkov:skip=CKV_GCP_41:actAs acotado por condición a las cuentas academico-* (requerido para desplegar Cloud Run)
  #checkov:skip=CKV_GCP_49:actAs acotado por condición a las cuentas academico-*
  project = var.project_id
  role    = "roles/iam.serviceAccountUser"
  member  = google_service_account.deploy.member
  condition {
    title      = "solo-cuentas-academico"
    expression = "resource.name.extract('serviceAccounts/{sa}@').startsWith('academico-')"
  }
}

resource "google_storage_bucket_iam_member" "estado" {
  for_each = { plan = google_service_account.plan.member, deploy = google_service_account.deploy.member }
  bucket   = google_storage_bucket.tfstate.name
  role     = "roles/storage.objectUser"
  member   = each.value
}

output "workload_identity_provider" {
  value = google_iam_workload_identity_pool_provider.github.name
}

output "plan_service_account" {
  value = google_service_account.plan.email
}

output "deploy_service_account" {
  value = google_service_account.deploy.email
}

output "tfstate_bucket" {
  value = google_storage_bucket.tfstate.name
}
