# ===========================================================================
# Observabilidad: SLI/SLO, percentiles p95/p99, burn-rate multiventana,
# alarmas de despliegue (rollback) y dashboard operativo.
#
# SLI de disponibilidad = 1 - (5XX / total) medido en API Gateway (visión cliente)
# SLO = 99.9 % en 30 días  -> presupuesto de error = 0.1 % (≈ 43 min/mes)
# SLI de latencia       = p95 / p99 de Latency en API Gateway
# ===========================================================================
locals {
  error_budget = 1 - var.slo.availability_target # 0.001
  api_dims     = { ApiName = aws_api_gateway_rest_api.api.name, Stage = aws_api_gateway_stage.v1.stage_name }
  lambda_dims  = { FunctionName = aws_lambda_function.api.function_name, Resource = "${aws_lambda_function.api.function_name}:${aws_lambda_alias.live.name}" }
  alarm_topic  = [aws_sns_topic.alerts.arn]

  # Ventanas de burn-rate (Google SRE Workbook, cap. 5): par larga/corta.
  burn_windows = {
    fast_long  = { period = 3600, factor = 14.4 } # 2 % del presupuesto en 1 h  -> page
    fast_short = { period = 300, factor = 14.4 }
    slow_long  = { period = 21600, factor = 6 } # 5 % del presupuesto en 6 h  -> page
    slow_short = { period = 1800, factor = 6 }
  }
}

resource "aws_sns_topic" "alerts" {
  name              = "${local.name}-alerts"
  kms_master_key_id = aws_kms_key.main.id
}

resource "aws_sns_topic_subscription" "email" {
  count     = var.alarm_email == "" ? 0 : 1
  topic_arn = aws_sns_topic.alerts.arn
  protocol  = "email"
  endpoint  = var.alarm_email
}

# ---------------- Alarmas de despliegue (disparan rollback en CodeDeploy) ----
resource "aws_cloudwatch_metric_alarm" "lambda_error_rate" {
  alarm_name          = "${local.name}-lambda-error-rate"
  alarm_description   = "Tasa de errores del alias live > 2 % (2 de 3 min). Dispara rollback."
  comparison_operator = "GreaterThanThreshold"
  threshold           = 2
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_topic
  ok_actions          = local.alarm_topic

  metric_query {
    id          = "rate"
    expression  = "100 * errors / MAX([errors, invocations])"
    label       = "ErrorRate%"
    return_data = true
  }
  metric_query {
    id = "errors"
    metric {
      namespace   = "AWS/Lambda"
      metric_name = "Errors"
      dimensions  = local.lambda_dims
      period      = 60
      stat        = "Sum"
    }
  }
  metric_query {
    id = "invocations"
    metric {
      namespace   = "AWS/Lambda"
      metric_name = "Invocations"
      dimensions  = local.lambda_dims
      period      = 60
      stat        = "Sum"
    }
  }
}

resource "aws_cloudwatch_metric_alarm" "lambda_p99_duration" {
  alarm_name          = "${local.name}-lambda-p99-duration"
  alarm_description   = "Duración p99 del alias live > ${var.slo.latency_p99_ms} ms (3 de 5 min). Dispara rollback."
  namespace           = "AWS/Lambda"
  metric_name         = "Duration"
  dimensions          = local.lambda_dims
  extended_statistic  = "p99"
  period              = 60
  evaluation_periods  = 5
  datapoints_to_alarm = 3
  threshold           = var.slo.latency_p99_ms
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_topic
}

resource "aws_cloudwatch_metric_alarm" "lambda_throttles" {
  alarm_name          = "${local.name}-lambda-throttles"
  alarm_description   = "Throttling del alias live (capacidad insuficiente)."
  namespace           = "AWS/Lambda"
  metric_name         = "Throttles"
  dimensions          = local.lambda_dims
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 5
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_topic
}

resource "aws_cloudwatch_metric_alarm" "api_5xx_rate" {
  alarm_name          = "${local.name}-api-5xx-rate"
  alarm_description   = "Tasa de 5XX en API Gateway > 1 % (2 de 3 min)."
  comparison_operator = "GreaterThanThreshold"
  threshold           = 1
  evaluation_periods  = 3
  datapoints_to_alarm = 2
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_topic
  ok_actions          = local.alarm_topic

  metric_query {
    id          = "rate"
    expression  = "100 * e5 / MAX([e5, cnt])"
    label       = "5XXRate%"
    return_data = true
  }
  metric_query {
    id = "e5"
    metric {
      namespace   = "AWS/ApiGateway"
      metric_name = "5XXError"
      dimensions  = local.api_dims
      period      = 60
      stat        = "Sum"
    }
  }
  metric_query {
    id = "cnt"
    metric {
      namespace   = "AWS/ApiGateway"
      metric_name = "Count"
      dimensions  = local.api_dims
      period      = 60
      stat        = "Sum"
    }
  }
}

# ---------------- Alarmas de SLO de latencia (p95 / p99 extremo a extremo) ---
resource "aws_cloudwatch_metric_alarm" "api_latency" {
  for_each = {
    p95 = var.slo.latency_p95_ms
    p99 = var.slo.latency_p99_ms
  }
  alarm_name          = "${local.name}-api-latency-${each.key}"
  alarm_description   = "SLO de latencia: ${each.key} de API Gateway > ${each.value} ms durante 10 de 15 min."
  namespace           = "AWS/ApiGateway"
  metric_name         = "Latency"
  dimensions          = local.api_dims
  extended_statistic  = each.key
  period              = 60
  evaluation_periods  = 15
  datapoints_to_alarm = 10
  threshold           = each.value
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_topic
}

# ---------------- Burn-rate del presupuesto de error (multiventana) ----------
resource "aws_cloudwatch_metric_alarm" "burn_rate" {
  for_each = local.burn_windows

  alarm_name          = "${local.name}-slo-burn-${replace(each.key, "_", "-")}"
  alarm_description   = "Burn rate > ${each.value.factor}x del presupuesto de error en ventana de ${each.value.period / 60} min."
  comparison_operator = "GreaterThanThreshold"
  threshold           = each.value.factor
  evaluation_periods  = 1
  treat_missing_data  = "notBreaching"

  metric_query {
    id          = "burn"
    expression  = "(e5 / MAX([e5, cnt])) / ${local.error_budget}"
    label       = "BurnRate"
    return_data = true
  }
  metric_query {
    id = "e5"
    metric {
      namespace   = "AWS/ApiGateway"
      metric_name = "5XXError"
      dimensions  = local.api_dims
      period      = each.value.period
      stat        = "Sum"
    }
  }
  metric_query {
    id = "cnt"
    metric {
      namespace   = "AWS/ApiGateway"
      metric_name = "Count"
      dimensions  = local.api_dims
      period      = each.value.period
      stat        = "Sum"
    }
  }
}

# Page sólo si la ventana larga Y la corta superan el umbral (precisión + reset rápido).
resource "aws_cloudwatch_composite_alarm" "slo_fast_burn" {
  alarm_name        = "${local.name}-slo-fast-burn"
  alarm_description = "PAGE: se consume 2 % del presupuesto mensual en 1 h."
  alarm_rule        = "ALARM(\"${aws_cloudwatch_metric_alarm.burn_rate["fast_long"].alarm_name}\") AND ALARM(\"${aws_cloudwatch_metric_alarm.burn_rate["fast_short"].alarm_name}\")"
  alarm_actions     = local.alarm_topic
}

resource "aws_cloudwatch_composite_alarm" "slo_slow_burn" {
  alarm_name        = "${local.name}-slo-slow-burn"
  alarm_description = "TICKET: se consume 5 % del presupuesto mensual en 6 h."
  alarm_rule        = "ALARM(\"${aws_cloudwatch_metric_alarm.burn_rate["slow_long"].alarm_name}\") AND ALARM(\"${aws_cloudwatch_metric_alarm.burn_rate["slow_short"].alarm_name}\")"
  alarm_actions     = local.alarm_topic
}

# ---------------- Datos / resiliencia ---------------------------------------
resource "aws_cloudwatch_metric_alarm" "dynamodb_throttles" {
  alarm_name          = "${local.name}-dynamodb-throttled"
  alarm_description   = "Peticiones a DynamoDB limitadas (hot partition o pico)."
  namespace           = "AWS/DynamoDB"
  metric_name         = "ThrottledRequests"
  dimensions          = { TableName = aws_dynamodb_table.orders.name }
  statistic           = "Sum"
  period              = 60
  evaluation_periods  = 3
  threshold           = 10
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_topic
}

resource "aws_cloudwatch_metric_alarm" "dynamodb_replication_latency" {
  count               = var.enable_dr_replica ? 1 : 0
  alarm_name          = "${local.name}-dynamodb-replication-latency"
  alarm_description   = "Latencia de replicación a ${var.dr_region} > 5 s (RPO en riesgo)."
  namespace           = "AWS/DynamoDB"
  metric_name         = "ReplicationLatency"
  dimensions          = { TableName = aws_dynamodb_table.orders.name, ReceivingRegion = var.dr_region }
  statistic           = "Average"
  period              = 60
  evaluation_periods  = 5
  threshold           = 5000
  comparison_operator = "GreaterThanThreshold"
  treat_missing_data  = "notBreaching"
  alarm_actions       = local.alarm_topic
}

# ---------------- Dashboard ---------------------------------------------------
resource "aws_cloudwatch_dashboard" "slo" {
  dashboard_name = "${local.name}-slo"
  dashboard_body = jsonencode({
    widgets = [
      {
        type = "metric", x = 0, y = 0, width = 12, height = 6
        properties = {
          title  = "Disponibilidad (SLI) vs SLO ${var.slo.availability_target * 100}%"
          region = var.region
          view   = "timeSeries"
          period = 300
          metrics = [
            [{ expression = "100 * (1 - e5 / MAX([e5, cnt]))", label = "Disponibilidad %", id = "sli" }],
            ["AWS/ApiGateway", "5XXError", "ApiName", local.api_dims.ApiName, "Stage", local.api_dims.Stage, { id = "e5", stat = "Sum", visible = false }],
            ["AWS/ApiGateway", "Count", "ApiName", local.api_dims.ApiName, "Stage", local.api_dims.Stage, { id = "cnt", stat = "Sum", visible = false }],
          ]
          annotations = { horizontal = [{ value = var.slo.availability_target * 100, label = "SLO" }] }
          yAxis       = { left = { min = 99, max = 100 } }
        }
      },
      {
        type = "metric", x = 12, y = 0, width = 12, height = 6
        properties = {
          title  = "Latencia API p50 / p95 / p99 (ms)"
          region = var.region
          period = 60
          metrics = [
            ["AWS/ApiGateway", "Latency", "ApiName", local.api_dims.ApiName, "Stage", local.api_dims.Stage, { stat = "p50" }],
            ["...", { stat = "p95" }],
            ["...", { stat = "p99" }],
          ]
          annotations = { horizontal = [
            { value = var.slo.latency_p95_ms, label = "SLO p95" },
            { value = var.slo.latency_p99_ms, label = "SLO p99" },
          ] }
        }
      },
      {
        type = "metric", x = 0, y = 6, width = 8, height = 6
        properties = {
          title  = "Lambda: invocaciones, errores, throttles"
          region = var.region
          period = 60
          stat   = "Sum"
          metrics = [
            ["AWS/Lambda", "Invocations", "FunctionName", local.lambda_dims.FunctionName, "Resource", local.lambda_dims.Resource],
            ["...", "Errors", ".", ".", ".", "."],
            ["...", "Throttles", ".", ".", ".", "."],
          ]
        }
      },
      {
        type = "metric", x = 8, y = 6, width = 8, height = 6
        properties = {
          title  = "Lambda: concurrencia y concurrencia aprovisionada"
          region = var.region
          period = 60
          stat   = "Maximum"
          metrics = [
            ["AWS/Lambda", "ConcurrentExecutions", "FunctionName", local.lambda_dims.FunctionName, "Resource", local.lambda_dims.Resource],
            ["...", "ProvisionedConcurrencyUtilization", ".", ".", ".", "."],
          ]
        }
      },
      {
        type = "metric", x = 16, y = 6, width = 8, height = 6
        properties = {
          title  = "Negocio: pedidos creados / rechazados"
          region = var.region
          period = 300
          stat   = "Sum"
          metrics = [
            ["OrdersPlatform", "OrdersCreated", "service", "orders-api"],
            [".", "OrderValidationFailed", ".", "."],
            [".", "UnhandledErrors", ".", "."],
          ]
        }
      },
      {
        type = "alarm", x = 0, y = 12, width = 24, height = 4
        properties = {
          title = "Estado de alarmas SLO y despliegue"
          alarms = concat(
            [for a in aws_cloudwatch_metric_alarm.api_latency : a.arn],
            [
              aws_cloudwatch_composite_alarm.slo_fast_burn.arn,
              aws_cloudwatch_composite_alarm.slo_slow_burn.arn,
              aws_cloudwatch_metric_alarm.lambda_error_rate.arn,
              aws_cloudwatch_metric_alarm.lambda_p99_duration.arn,
              aws_cloudwatch_metric_alarm.api_5xx_rate.arn,
            ]
          )
        }
      },
    ]
  })
}
