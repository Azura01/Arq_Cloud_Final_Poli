# ===========================================================================
# Bootstrap (se aplica UNA vez, manualmente, con credenciales de administrador):
#  * Bucket S3 + tabla DynamoDB para el estado remoto de Terraform.
#  * Proveedor OIDC de GitHub y dos roles federados (sin llaves de larga duración):
#      - orders-gha-plan   : sólo lectura, para PRs.
#      - orders-gha-deploy : despliegue, sólo desde la rama main / environments.
#    Ambos acotados por un permissions boundary.
# ===========================================================================
terraform {
  required_version = ">= 1.6.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "github_repository" {
  type    = string
  default = "Azura01/Arq_Cloud_Final_Poli"
}

provider "aws" {
  region = var.region
  default_tags {
    tags = { Project = "orders", ManagedBy = "terraform", Stack = "bootstrap" }
  }
}

data "aws_caller_identity" "current" {}

locals {
  account = data.aws_caller_identity.current.account_id
  prefix  = "orders"
}

# ---------------- Estado remoto ---------------------------------------------
resource "aws_s3_bucket" "state" {
  bucket = "${local.prefix}-tfstate-${local.account}"
  #checkov:skip=CKV_AWS_144:Replicación entre regiones del estado innecesaria para el alcance académico
  #checkov:skip=CKV_AWS_18:Access logging del bucket de estado se delega a CloudTrail data events
  #checkov:skip=CKV2_AWS_62:Notificaciones de eventos no requeridas para el bucket de estado
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_kms_key" "state" {
  description         = "CMK estado Terraform"
  enable_key_rotation = true
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AccountAdmin"
      Effect    = "Allow"
      Principal = { AWS = "arn:aws:iam::${local.account}:root" }
      Action    = "kms:*"
      Resource  = "*"
    }]
  })
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.state.arn
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "expire-old-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

resource "aws_dynamodb_table" "lock" {
  name         = "${local.prefix}-tfstate-lock"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"
  attribute {
    name = "LockID"
    type = "S"
  }
  point_in_time_recovery {
    enabled = true
  }
  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.state.arn
  }
}

# ---------------- GitHub OIDC -------------------------------------------------
resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["6938fd4d98bab03faadb97b34396831e3780aea1"]
}

data "aws_iam_policy_document" "trust_plan" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["repo:${var.github_repository}:*"]
    }
  }
}

# Sólo los environments 'dev' y 'prod' (protegidos en GitHub) pueden desplegar.
data "aws_iam_policy_document" "trust_deploy" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values = [
        "repo:${var.github_repository}:environment:dev",
        "repo:${var.github_repository}:environment:prod",
      ]
    }
  }
}

# Permissions boundary: techo máximo para ambos roles. Aunque una política
# adjunta se amplíe por error, nunca podrá salir de estos servicios ni tocar IAM
# fuera del prefijo del proyecto.
data "aws_iam_policy_document" "boundary" {
  # Un permissions boundary es un TECHO, no una concesión: los comodines por
  # servicio son intencionales; el permiso efectivo es la intersección con la
  # política del rol, que sí está acotada por ARN.
  #checkov:skip=CKV_AWS_356:Boundary = techo de permisos, no concesión
  #checkov:skip=CKV_AWS_111:Boundary = techo de permisos, no concesión
  #checkov:skip=CKV_AWS_110:Boundary = techo de permisos; incluye Deny explícito anti-escalada
  #checkov:skip=CKV_AWS_109:Boundary = techo de permisos, no concesión
  #checkov:skip=CKV_AWS_108:Boundary = techo de permisos, no concesión
  statement {
    sid    = "AllowedServices"
    effect = "Allow"
    actions = [
      "lambda:*", "apigateway:*", "dynamodb:*", "logs:*", "cloudwatch:*", "sns:*",
      "codedeploy:*", "kms:*", "secretsmanager:*", "wafv2:*", "xray:*",
      "application-autoscaling:*", "s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:ListBucket", "s3:GetBucket*", "sts:GetCallerIdentity", "iam:Get*", "iam:List*",
      "access-analyzer:ValidatePolicy", "tag:GetResources",
    ]
    resources = ["*"]
  }
  statement {
    sid       = "ProjectScopedIam"
    effect    = "Allow"
    actions   = ["iam:CreateRole", "iam:DeleteRole", "iam:PutRolePolicy", "iam:DeleteRolePolicy", "iam:AttachRolePolicy", "iam:DetachRolePolicy", "iam:TagRole", "iam:UntagRole", "iam:UpdateAssumeRolePolicy", "iam:PassRole", "iam:CreateServiceLinkedRole"]
    resources = ["arn:aws:iam::${local.account}:role/${local.prefix}-*", "arn:aws:iam::${local.account}:role/aws-service-role/*"]
  }
  statement {
    sid       = "NoBoundaryTampering"
    effect    = "Deny"
    actions   = ["iam:DeleteRolePermissionsBoundary", "iam:PutRolePermissionsBoundary", "iam:CreatePolicyVersion", "iam:DeletePolicy"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "boundary" {
  name   = "${local.prefix}-gha-boundary"
  policy = data.aws_iam_policy_document.boundary.json
}

resource "aws_iam_role" "plan" {
  name                 = "${local.prefix}-gha-plan"
  assume_role_policy   = data.aws_iam_policy_document.trust_plan.json
  permissions_boundary = aws_iam_policy.boundary.arn
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "plan_readonly" {
  role       = aws_iam_role.plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "state_access" {
  statement {
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/orders/*"]
  }
  statement {
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }
  statement {
    actions   = ["dynamodb:GetItem", "dynamodb:PutItem", "dynamodb:DeleteItem"]
    resources = [aws_dynamodb_table.lock.arn]
  }
  statement {
    actions   = ["kms:Decrypt", "kms:Encrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.state.arn]
  }
  statement {
    actions   = ["access-analyzer:ValidatePolicy"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "plan_state" {
  name   = "state-access"
  role   = aws_iam_role.plan.id
  policy = data.aws_iam_policy_document.state_access.json
}

resource "aws_iam_role" "deploy" {
  name                 = "${local.prefix}-gha-deploy"
  assume_role_policy   = data.aws_iam_policy_document.trust_deploy.json
  permissions_boundary = aws_iam_policy.boundary.arn
  max_session_duration = 3600
}

# Política de despliegue: servicios del stack, recursos con prefijo del proyecto.
data "aws_iam_policy_document" "deploy" {
  source_policy_documents = [data.aws_iam_policy_document.state_access.json]

  statement {
    sid = "ProjectResources"
    actions = [
      "lambda:*", "dynamodb:*", "logs:*", "sns:*", "codedeploy:*", "secretsmanager:*",
    ]
    resources = [
      "arn:aws:lambda:*:${local.account}:function:${local.prefix}-*",
      "arn:aws:lambda:*:${local.account}:function:CodeDeployHook_${local.prefix}-*",
      "arn:aws:dynamodb:*:${local.account}:table/${local.prefix}-*",
      "arn:aws:logs:*:${local.account}:log-group:*${local.prefix}-*",
      "arn:aws:sns:*:${local.account}:${local.prefix}-*",
      "arn:aws:codedeploy:*:${local.account}:application:${local.prefix}-*",
      "arn:aws:codedeploy:*:${local.account}:deploymentgroup:${local.prefix}-*",
      "arn:aws:codedeploy:*:${local.account}:deploymentconfig:*",
      "arn:aws:secretsmanager:*:${local.account}:secret:${local.prefix}-*",
    ]
  }

  statement {
    # Servicios sin ARN conocido antes de crear el recurso (IDs aleatorios).
    sid = "ServicesWithoutPredictableArns"
    actions = [
      "apigateway:*", "wafv2:*", "kms:*", "cloudwatch:*", "application-autoscaling:*",
      "logs:DescribeLogGroups", "lambda:GetAccountSettings",
    ]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "aws:RequestedRegion"
      values   = ["us-east-1", "us-west-2"]
    }
  }

  statement {
    sid = "ProjectRoles"
    actions = [
      "iam:CreateRole", "iam:DeleteRole", "iam:GetRole", "iam:PutRolePolicy", "iam:GetRolePolicy",
      "iam:DeleteRolePolicy", "iam:AttachRolePolicy", "iam:DetachRolePolicy", "iam:ListRolePolicies",
      "iam:ListAttachedRolePolicies", "iam:TagRole", "iam:UntagRole", "iam:ListInstanceProfilesForRole",
      "iam:UpdateAssumeRolePolicy",
    ]
    resources = ["arn:aws:iam::${local.account}:role/${local.prefix}-*"]
  }

  statement {
    sid       = "PassOnlyToExpectedServices"
    actions   = ["iam:PassRole"]
    resources = ["arn:aws:iam::${local.account}:role/${local.prefix}-*"]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["lambda.amazonaws.com", "codedeploy.amazonaws.com", "apigateway.amazonaws.com"]
    }
  }

  statement {
    sid       = "ServiceLinkedRoles"
    actions   = ["iam:CreateServiceLinkedRole"]
    resources = ["arn:aws:iam::${local.account}:role/aws-service-role/*"]
  }
}

resource "aws_iam_role_policy" "deploy" {
  name   = "deploy"
  role   = aws_iam_role.deploy.id
  policy = data.aws_iam_policy_document.deploy.json
}

output "state_bucket" { value = aws_s3_bucket.state.bucket }
output "lock_table" { value = aws_dynamodb_table.lock.name }
output "plan_role_arn" { value = aws_iam_role.plan.arn }
output "deploy_role_arn" { value = aws_iam_role.deploy.arn }
