terraform {
  required_providers { aws = { source = "hashicorp/aws" } }
}
variable "region" { type = string }
variable "table" { type = string }
variable "issuer" { type = string }
variable "client" { type = string }
variable "withdrawn" { type = bool }
locals {
  name      = "orders-active-active"
  table_arn = "arn:aws:dynamodb:${var.region}:${var.account_id}:table/${var.table}"
}
resource "aws_iam_role" "api" {
  name               = "${local.name}-${var.region}"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Principal = { Service = "lambda.amazonaws.com" }, Action = "sts:AssumeRole" }] })
}
resource "aws_cloudwatch_log_group" "api" {
  name              = "/aws/lambda/${local.name}"
  retention_in_days = 7
}
resource "aws_iam_role_policy" "api" {
  role = aws_iam_role.api.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["dynamodb:GetItem", "dynamodb:PutItem"], Resource = local.table_arn },
    { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.api.arn}:*" }
  ] })
}
resource "aws_lambda_function" "api" {
  function_name    = local.name
  role             = aws_iam_role.api.arn
  filename         = "${path.root}/handler.zip"
  source_code_hash = filebase64sha256("${path.root}/handler.zip")
  runtime          = "python3.13"
  handler          = "handler.handler"
  timeout          = 8
  environment { variables = { TABLE_NAME = var.table, WITHDRAWN = tostring(var.withdrawn) } }
  depends_on = [aws_iam_role_policy.api]
}
resource "aws_apigatewayv2_api" "api" {
  name          = local.name
  protocol_type = "HTTP"
}
resource "aws_apigatewayv2_authorizer" "jwt" {
  name             = "orders-scopes"
  api_id           = aws_apigatewayv2_api.api.id
  authorizer_type  = "JWT"
  identity_sources = ["$request.header.Authorization"]
  jwt_configuration {
    issuer   = var.issuer
    audience = [var.client]
  }
}
resource "aws_apigatewayv2_integration" "lambda" {
  api_id                 = aws_apigatewayv2_api.api.id
  integration_type       = "AWS_PROXY"
  integration_uri        = aws_lambda_function.api.invoke_arn
  payload_format_version = "2.0"
}
resource "aws_apigatewayv2_route" "routes" {
  for_each             = { "GET /health" = "", "GET /orders/{id}" = "orders/read", "PUT /orders/{id}" = "orders/write" }
  api_id               = aws_apigatewayv2_api.api.id
  route_key            = each.key
  target               = "integrations/${aws_apigatewayv2_integration.lambda.id}"
  authorization_type   = each.value == "" ? "NONE" : "JWT"
  authorizer_id        = each.value == "" ? null : aws_apigatewayv2_authorizer.jwt.id
  authorization_scopes = each.value == "" ? null : [each.value]
}
resource "aws_lambda_permission" "api" {
  action        = "lambda:InvokeFunction"
  function_name = aws_lambda_function.api.function_name
  principal     = "apigateway.amazonaws.com"
  source_arn    = "${aws_apigatewayv2_api.api.execution_arn}/*/*"
}
resource "aws_apigatewayv2_stage" "live" {
  api_id      = aws_apigatewayv2_api.api.id
  name        = "$default"
  auto_deploy = true
  default_route_settings {
    throttling_burst_limit   = 20
    throttling_rate_limit    = 10
    detailed_metrics_enabled = false
  }
}
output "url" { value = aws_apigatewayv2_api.api.api_endpoint }
output "api_id" { value = aws_apigatewayv2_api.api.id }

variable "account_id" { type = string }
