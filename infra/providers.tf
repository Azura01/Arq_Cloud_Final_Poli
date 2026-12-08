locals {
  name = "${var.project}-${var.environment}"

  tags = {
    Project     = var.project
    Environment = var.environment
    ManagedBy   = "terraform"
    Repository  = var.repository
    CostCenter  = "arquitectura-cloud"
  }
}

provider "aws" {
  region = var.region
  default_tags { tags = local.tags }
}

# Región secundaria (DR) para la réplica de la tabla global y su llave KMS.
provider "aws" {
  alias  = "dr"
  region = var.dr_region
  default_tags { tags = local.tags }
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
