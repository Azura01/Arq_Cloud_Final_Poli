# ---------------------------------------------------------------------------
# Rol de ejecución de la Lambda: mínimo privilegio (acciones y ARNs exactos).
# Validado en el pipeline con Checkov, OPA/Conftest e IAM Access Analyzer.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "lambda_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["lambda.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.current.account_id]
    }
  }
}

resource "aws_iam_role" "lambda" {
  name               = "${local.name}-api-exec"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "lambda" {
  statement {
    sid       = "OrdersTableReadWrite"
    actions   = ["dynamodb:GetItem", "dynamodb:PutItem"]
    resources = [aws_dynamodb_table.orders.arn]
  }

  statement {
    sid       = "ReadPaymentSecret"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.payment_api_key.arn]
  }

  statement {
    sid       = "UseCmk"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey"]
    resources = [aws_kms_key.main.arn]
  }

  statement {
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.lambda.arn}:*"]
  }

  statement {
    # X-Ray no admite permisos a nivel de recurso: "*" es el mínimo posible.
    sid       = "XRayTracing"
    actions   = ["xray:PutTraceSegments", "xray:PutTelemetryRecords"]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "lambda" {
  name   = "least-privilege"
  role   = aws_iam_role.lambda.id
  policy = data.aws_iam_policy_document.lambda.json
}

# ---------------------------------------------------------------------------
# Rol del hook de pre-tráfico: sólo invoca versiones de la función principal y
# reporta el estado del hook a su propio deployment group.
# ---------------------------------------------------------------------------
resource "aws_iam_role" "hook" {
  name               = "${local.name}-pretraffic-hook"
  assume_role_policy = data.aws_iam_policy_document.lambda_assume.json
}

data "aws_iam_policy_document" "hook" {
  statement {
    sid       = "InvokeCandidateVersion"
    actions   = ["lambda:InvokeFunction"]
    resources = ["${aws_lambda_function.api.arn}:*"]
  }

  statement {
    sid     = "ReportHookStatus"
    actions = ["codedeploy:PutLifecycleEventHookExecutionStatus", "codedeploy:GetDeployment"]
    resources = [
      "arn:${data.aws_partition.current.partition}:codedeploy:${var.region}:${data.aws_caller_identity.current.account_id}:deploymentgroup:${aws_codedeploy_app.api.name}/${local.name}-api"
    ]
  }

  statement {
    sid       = "ReadRevision"
    actions   = ["codedeploy:GetApplicationRevision"]
    resources = [aws_codedeploy_app.api.arn]
  }

  statement {
    sid       = "WriteOwnLogs"
    actions   = ["logs:CreateLogStream", "logs:PutLogEvents"]
    resources = ["${aws_cloudwatch_log_group.hook.arn}:*"]
  }
}

resource "aws_iam_role_policy" "hook" {
  name   = "least-privilege"
  role   = aws_iam_role.hook.id
  policy = data.aws_iam_policy_document.hook.json
}

# ---------------------------------------------------------------------------
# Rol de servicio de CodeDeploy: política administrada *Limited*, que sólo
# permite invocar hooks cuyo nombre empiece por CodeDeployHook_.
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "codedeploy_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["codedeploy.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "codedeploy" {
  name               = "${local.name}-codedeploy"
  assume_role_policy = data.aws_iam_policy_document.codedeploy_assume.json
}

resource "aws_iam_role_policy_attachment" "codedeploy" {
  role       = aws_iam_role.codedeploy.name
  policy_arn = "arn:${data.aws_partition.current.partition}:iam::aws:policy/service-role/AWSCodeDeployRoleForLambdaLimited"
}
