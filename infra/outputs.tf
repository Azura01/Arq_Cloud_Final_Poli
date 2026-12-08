output "api_url" {
  description = "URL base de la API."
  value       = aws_api_gateway_stage.v1.invoke_url
}

output "lambda_function_name" {
  value = aws_lambda_function.api.function_name
}

output "lambda_published_version" {
  description = "Versión publicada en este apply (objetivo del canary)."
  value       = aws_lambda_function.api.version
}

output "lambda_alias" {
  value = aws_lambda_alias.live.name
}

output "codedeploy_app" {
  value = aws_codedeploy_app.api.name
}

output "codedeploy_group" {
  value = aws_codedeploy_deployment_group.api.deployment_group_name
}

output "pre_traffic_hook_arn" {
  value = aws_lambda_function.pre_traffic_hook.arn
}

output "dashboard_url" {
  value = "https://${var.region}.console.aws.amazon.com/cloudwatch/home?region=${var.region}#dashboards:name=${aws_cloudwatch_dashboard.slo.dashboard_name}"
}

output "dynamodb_table" {
  value = aws_dynamodb_table.orders.name
}
