package main

import rego.v1

tags := {"Project": "orders", "Environment": "dev", "ManagedBy": "terraform"}

plan(rs) := {"resource_changes": rs}

rc(type, after) := {"address": sprintf("%s.x", [type]), "type": type, "change": {"actions": ["create"], "after": after}}

policy(stmts) := rc("aws_iam_role_policy", {"policy": json.marshal({"Version": "2012-10-17", "Statement": stmts})})

test_wildcard_action_denied if {
	count(deny) > 0 with input as plan([policy([{"Effect": "Allow", "Action": "*", "Resource": "*"}])])
}

test_service_wildcard_denied if {
	some m in deny with input as plan([policy([{"Effect": "Allow", "Action": "dynamodb:*", "Resource": "arn:aws:dynamodb:us-east-1:1:table/t"}])])
	contains(m, "comodín")
}

test_xray_star_allowed if {
	count(deny) == 0 with input as plan([policy([{"Effect": "Allow", "Action": ["xray:PutTraceSegments"], "Resource": "*"}])])
}

test_scoped_policy_allowed if {
	count(deny) == 0 with input as plan([policy([{"Effect": "Allow", "Action": ["dynamodb:GetItem"], "Resource": "arn:aws:dynamodb:us-east-1:1:table/t"}])])
}

test_dynamodb_without_pitr_denied if {
	some m in deny with input as plan([rc("aws_dynamodb_table", {
		"tags_all": tags,
		"point_in_time_recovery": [{"enabled": false}],
		"server_side_encryption": [{"enabled": true}],
	})])
	contains(m, "PITR")
}

test_lambda_plain_secret_denied if {
	some m in deny with input as plan([rc("aws_lambda_function", {
		"tags_all": tags,
		"tracing_config": [{"mode": "Active"}],
		"reserved_concurrent_executions": 5,
		"environment": [{"variables": {"PAYMENT_API_KEY": "sk_live_123"}}],
	})])
	contains(m, "secreto")
}

test_lambda_secret_arn_allowed if {
	count(deny) == 0 with input as plan([rc("aws_lambda_function", {
		"tags_all": tags,
		"tracing_config": [{"mode": "Active"}],
		"reserved_concurrent_executions": 5,
		"environment": [{"variables": {"PAYMENT_SECRET": "arn:aws:secretsmanager:us-east-1:1:secret:x"}}],
	})])
}

test_missing_tags_denied if {
	some m in deny with input as plan([rc("aws_sns_topic", {"tags_all": {"Project": "orders"}})])
	contains(m, "tags")
}

test_codedeploy_without_rollback_denied if {
	some m in deny with input as plan([rc("aws_codedeploy_deployment_group", {
		"tags_all": tags,
		"deployment_config_name": "CodeDeployDefault.LambdaCanary10Percent5Minutes",
		"auto_rollback_configuration": [{"enabled": false}],
		"alarm_configuration": [{"alarms": ["a"]}],
	})])
	contains(m, "rollback")
}

test_prod_all_at_once_warns if {
	count(warn) == 1 with input as plan([rc("aws_codedeploy_deployment_group", {
		"tags_all": object.union(tags, {"Environment": "prod"}),
		"deployment_config_name": "CodeDeployDefault.LambdaAllAtOnce",
		"auto_rollback_configuration": [{"enabled": true}],
		"alarm_configuration": [{"alarms": ["a"]}],
	})])
}
