terraform {
  required_version = ">= 1.5"
  backend "local" {}
  required_providers {
    aws = { source = "hashicorp/aws", version = "= 6.75.0" }
  }
}
provider "aws" {
  region              = "us-east-2"
  allowed_account_ids = [var.account_id]
}
provider "aws" {
  alias               = "virginia"
  region              = "us-east-1"
  allowed_account_ids = [var.account_id]
}
variable "child_zone" {
  description = "Dedicated public child zone delegated specifically for the Orders capstone"
  type        = string
}
locals {
  hostname = "orders.${trimsuffix(var.child_zone, ".")}"
}
resource "aws_route53_zone" "lab" {
  name = var.child_zone
  tags = { Project = "orders-active-active" }
}
resource "aws_acm_certificate" "ohio" {
  domain_name       = local.hostname
  validation_method = "DNS"
}
resource "aws_acm_certificate" "virginia" {
  provider          = aws.virginia
  domain_name       = local.hostname
  validation_method = "DNS"
}
locals {
  validation = one(aws_acm_certificate.ohio.domain_validation_options)
}
resource "aws_route53_record" "validation" {
  zone_id = aws_route53_zone.lab.zone_id
  name    = local.validation.resource_record_name
  type    = local.validation.resource_record_type
  ttl     = 300
  records = [local.validation.resource_record_value]
}
module "ohio" {
  source      = "./mapping"
  api_id      = var.ohio_api_id
  region      = "us-east-2"
  hostname    = local.hostname
  certificate = aws_acm_certificate.ohio.arn
  validation  = aws_route53_record.validation.fqdn
  zone_id     = aws_route53_zone.lab.zone_id
}
module "virginia" {
  source      = "./mapping"
  providers   = { aws = aws.virginia }
  api_id      = var.virginia_api_id
  region      = "us-east-1"
  hostname    = local.hostname
  certificate = aws_acm_certificate.virginia.arn
  validation  = aws_route53_record.validation.fqdn
  zone_id     = aws_route53_zone.lab.zone_id
}
output "delegation_nameservers" { value = aws_route53_zone.lab.name_servers }
output "hostname" { value = local.hostname }
output "health_checks" { value = { ohio = module.ohio.health_check, virginia = module.virginia.health_check } }

variable "account_id" {
  description = "AWS account authorized for this lab."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "Enter the 12-digit lab account ID."
  }
}

variable "ohio_api_id" { type = string }

variable "virginia_api_id" { type = string }
