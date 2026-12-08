# Llave KMS administrada por el cliente (CMK) para datos, logs, secretos y SNS.
data "aws_iam_policy_document" "kms" {
  #checkov:skip=CKV_AWS_356:En una key policy, Resource "*" se refiere a la propia llave
  #checkov:skip=CKV_AWS_111:Administración delegada a IAM de la cuenta (patrón estándar de AWS)
  #checkov:skip=CKV_AWS_109:Administración delegada a IAM de la cuenta (patrón estándar de AWS)
  statement {
    sid       = "AccountAdmin"
    actions   = ["kms:*"]
    resources = ["*"] # En políticas de llave, "*" = esta llave.
    principals {
      type        = "AWS"
      identifiers = ["arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }

  statement {
    sid       = "CloudWatchLogs"
    actions   = ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["logs.${var.region}.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values   = ["arn:${data.aws_partition.current.partition}:logs:${var.region}:${data.aws_caller_identity.current.account_id}:log-group:*${local.name}*"]
    }
  }

  statement {
    sid       = "CloudWatchAlarmsToSNS"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
  }
}

resource "aws_kms_key" "main" {
  description             = "CMK ${local.name}"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.kms.json
}

resource "aws_kms_alias" "main" {
  name          = "alias/${local.name}"
  target_key_id = aws_kms_key.main.key_id
}

resource "aws_kms_key" "dr" {
  count                   = var.enable_dr_replica ? 1 : 0
  provider                = aws.dr
  description             = "CMK ${local.name} (DR)"
  enable_key_rotation     = true
  deletion_window_in_days = 30
  policy                  = data.aws_iam_policy_document.kms_dr.json
}

data "aws_iam_policy_document" "kms_dr" {
  #checkov:skip=CKV_AWS_356:En una key policy, Resource "*" se refiere a la propia llave
  #checkov:skip=CKV_AWS_111:Administración delegada a IAM de la cuenta (patrón estándar de AWS)
  #checkov:skip=CKV_AWS_109:Administración delegada a IAM de la cuenta (patrón estándar de AWS)
  statement {
    sid       = "AccountAdmin"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:${data.aws_partition.current.partition}:iam::${data.aws_caller_identity.current.account_id}:root"]
    }
  }
}
