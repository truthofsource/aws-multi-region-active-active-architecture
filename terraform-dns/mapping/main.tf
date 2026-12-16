terraform {
  required_providers { aws = { source = "hashicorp/aws" } }
}
variable "region" { type = string }
variable "api_id" { type = string }
variable "hostname" { type = string }
variable "certificate" { type = string }
variable "validation" { type = string }
variable "zone_id" { type = string }
resource "aws_acm_certificate_validation" "cert" {
  certificate_arn         = var.certificate
  validation_record_fqdns = [var.validation]
}
resource "aws_apigatewayv2_domain_name" "shared" {
  domain_name = var.hostname
  domain_name_configuration {
    certificate_arn = aws_acm_certificate_validation.cert.certificate_arn
    endpoint_type   = "REGIONAL"
    security_policy = "TLS_1_2"
  }
}
resource "aws_apigatewayv2_api_mapping" "orders" {
  api_id      = var.api_id
  domain_name = aws_apigatewayv2_domain_name.shared.id
  stage       = "$default"
}
resource "aws_route53_health_check" "health" {
  fqdn              = "${var.api_id}.execute-api.${var.region}.amazonaws.com"
  port              = 443
  type              = "HTTPS"
  enable_sni        = true
  resource_path     = "/health"
  failure_threshold = 3
  request_interval  = 30
  tags              = { Name = "orders-capstone-${var.region}" }
}
resource "aws_route53_record" "orders" {
  zone_id        = var.zone_id
  name           = var.hostname
  type           = "A"
  set_identifier = var.region
  latency_routing_policy { region = var.region }
  alias {
    name                   = aws_apigatewayv2_domain_name.shared.domain_name_configuration[0].target_domain_name
    zone_id                = aws_apigatewayv2_domain_name.shared.domain_name_configuration[0].hosted_zone_id
    evaluate_target_health = false
  }
  health_check_id = aws_route53_health_check.health.id
  depends_on      = [aws_apigatewayv2_api_mapping.orders]
}
output "health_check" { value = aws_route53_health_check.health.id }
