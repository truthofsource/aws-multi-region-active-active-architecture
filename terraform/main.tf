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
provider "aws" {
  alias               = "issuer"
  region              = "us-west-2"
  allowed_account_ids = [var.account_id]
}
variable "withdraw_ohio" {
  type    = bool
  default = false
}
locals {
  project = "orders-active-active"
  seeds   = { "101" = ["Bolts", 8], "102" = ["Washers", 20], "103" = ["Brackets", 4], "104" = ["Cable ties", 12], "105" = ["Labels", 3], "106" = ["Fuses", 6] }
}
resource "aws_dynamodb_table" "orders" {
  name             = local.project
  billing_mode     = "PAY_PER_REQUEST"
  hash_key         = "order_id"
  stream_enabled   = true
  stream_view_type = "NEW_AND_OLD_IMAGES"
  attribute {
    name = "order_id"
    type = "S"
  }
  replica { region_name = "us-east-1" }
  tags = { Project = local.project }
}
resource "aws_dynamodb_table_item" "baseline" {
  for_each   = local.seeds
  table_name = aws_dynamodb_table.orders.name
  hash_key   = "order_id"
  item = jsonencode({
    order_id    = { S = "seed-${each.key}" }
    payload     = { S = jsonencode({ sku = each.value[0], quantity = tonumber(each.value[1]) }) }
    fingerprint = { S = sha256(jsonencode({ sku = each.value[0], quantity = tonumber(each.value[1]) })) }
  })
}
resource "aws_cognito_user_pool" "issuer" {
  provider       = aws.issuer
  name           = local.project
  user_pool_tier = "LITE"
  admin_create_user_config { allow_admin_create_user_only = true }
  tags = { Project = local.project }
}
resource "aws_cognito_user_pool_domain" "token" {
  provider     = aws.issuer
  domain       = "orders-capstone-${var.account_id}"
  user_pool_id = aws_cognito_user_pool.issuer.id
}
resource "aws_cognito_resource_server" "orders" {
  provider     = aws.issuer
  identifier   = "orders"
  name         = "Orders API"
  user_pool_id = aws_cognito_user_pool.issuer.id
  scope {
    scope_name        = "read"
    scope_description = "Read synthetic orders"
  }
  scope {
    scope_name        = "write"
    scope_description = "Submit synthetic orders"
  }
}
resource "aws_cognito_user_pool_client" "probe" {
  provider                             = aws.issuer
  name                                 = "orders-capstone-probe"
  user_pool_id                         = aws_cognito_user_pool.issuer.id
  generate_secret                      = true
  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["client_credentials"]
  allowed_oauth_scopes                 = aws_cognito_resource_server.orders.scope_identifiers
}
module "ohio" {
  source     = "./region"
  account_id = var.account_id
  region     = "us-east-2"
  table      = aws_dynamodb_table.orders.name
  issuer     = "https://${aws_cognito_user_pool.issuer.endpoint}"
  client     = aws_cognito_user_pool_client.probe.id
  withdrawn  = var.withdraw_ohio
}
module "virginia" {
  source     = "./region"
  account_id = var.account_id
  providers  = { aws = aws.virginia }
  region     = "us-east-1"
  table      = aws_dynamodb_table.orders.name
  issuer     = "https://${aws_cognito_user_pool.issuer.endpoint}"
  client     = aws_cognito_user_pool_client.probe.id
  withdrawn  = false
}
output "endpoints" { value = { ohio = module.ohio.url, virginia = module.virginia.url } }
output "api_ids" { value = { ohio = module.ohio.api_id, virginia = module.virginia.api_id } }
output "client_id" { value = aws_cognito_user_pool_client.probe.id }
output "pool_id" { value = aws_cognito_user_pool.issuer.id }

variable "account_id" {
  description = "AWS account authorized for this lab."
  type        = string
  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "Enter the 12-digit lab account ID."
  }
}
