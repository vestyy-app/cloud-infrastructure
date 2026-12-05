# Preserve existing Terraform addresses and the old bucket for manual data copying.
module "storage" {
  source = "../../modules/storage"

  bucket_name                 = var.retained_bucket_name
  cors_allowed_origins        = var.cors_allowed_origins
  cloudfront_distribution_arn = aws_cloudfront_distribution.assets.arn
}

# Retain the numbered dev bucket already created by CI.
module "assets_storage" {
  source = "../../modules/storage"

  bucket_name                 = var.previous_bucket_name
  cors_allowed_origins        = var.cors_allowed_origins
  cloudfront_distribution_arn = aws_cloudfront_distribution.assets.arn
}

# Services use the branded bucket; keep the previously created bucket intact.
module "active_storage" {
  source = "../../modules/storage"

  bucket_name                 = var.bucket_name
  cors_allowed_origins        = var.cors_allowed_origins
  cloudfront_distribution_arn = aws_cloudfront_distribution.assets.arn
}

module "queue" {
  source = "../../modules/queue"

  name                       = var.queue_name
  visibility_timeout_seconds = var.queue_visibility_timeout_seconds
}

module "cognito" {
  source = "../../modules/cognito"

  name                           = var.cognito_name
  secret_name_prefix             = var.secret_name_prefix
  secret_recovery_window_in_days = 0
}

# Shared runtime configuration: secret names, IAM read ARNs and the
# non-secret values consumed by both the backend and the Lambda.
module "app_config" {
  source = "../../modules/app_config"

  secret_name_prefix           = var.secret_name_prefix
  cognito_secret_arns          = module.cognito.secret_arns
  external_secrets             = { for key, value in var.external_secrets : key => value if key != "RESEND_API_KEY" }
  assets_bucket_name           = module.active_storage.bucket
  image_optimization_queue_url = module.queue.queue_url
}

# Dev EC2 service role.
module "service_role" {
  source = "../../modules/service_role"

  email_lambda_arn          = module.email.invoke_arn
  name                      = "dev-service-role"
  bucket_arn                = module.active_storage.bucket_arn
  queue_arn                 = module.queue.queue_arn
  secret_read_arns          = module.app_config.secret_read_arns
  cognito_user_pool_arn     = module.cognito.user_pool_arn
  realtime_namespace_arns   = values(module.realtime.namespace_arns)
  public_parameter_arns     = values(module.public_parameters.arns.backend)
  public_parameter_path_arn = module.public_parameters.path_arns.backend
}

# Dev image optimizer Lambda. It is published as an immutable version and the
# SQS queue consumes the "live" alias (see modules/image_optimizer_lambda).
module "image_optimizer" {
  source = "../../modules/image_optimizer_lambda"

  name                       = var.image_optimizer_lambda_name
  deployment_environment     = "dev"
  image_uri                  = "${var.image_optimizer_ecr_repository_uri}:${var.listing_processor_image_tag}"
  bucket_name                = module.active_storage.bucket
  bucket_arn                 = module.active_storage.bucket_arn
  queue_url                  = module.queue.queue_url
  queue_arn                  = module.queue.queue_arn
  watermark_text             = var.watermark_text
  email_lambda_arn           = module.email.invoke_arn
  environment_variables      = merge(module.app_config.public_environment, module.realtime.backend_environment, { EMAIL_LAMBDA_FUNCTION_NAME = module.email.invoke_arn })
  notification_namespace_arn = module.realtime.namespace_arns["notifications"]
  primary_jdbc_secret        = module.app_config.primary_jdbc_secret
}

module "realtime" {
  source = "../../modules/realtime"

  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  domain_name    = "dev.appsync.vestyy.com"
  hosted_zone_id = data.aws_route53_zone.assets.zone_id

  name                 = "dev-realtime"
  cognito_user_pool_id = module.cognito.user_pool_id
  cognito_client_id    = module.cognito.client_id
  alarm_actions        = var.realtime_alarm_actions
}

module "public_parameters" {
  source = "../../modules/public_parameters"

  environment = "dev"
  secret_environment_names = setsubtract(
    toset(keys(module.app_config.secret_names)),
    toset(keys(module.cognito.public_environment)),
  )
  # Keep the backend group for stable Terraform addresses. Only shared
  # infrastructure values belong here; service settings are injected directly.
  services = {
    backend = merge(
      module.cognito.public_environment,
      module.app_config.public_environment,
      module.realtime.backend_environment,
      { AWS_REGION = var.aws_region, EMAIL_LAMBDA_FUNCTION_NAME = module.email.invoke_arn },
    )
  }
}

# Provider credential stays in Secrets Manager and is read only by the email Lambda.
data "aws_secretsmanager_secret" "resend" {
  name = "${var.secret_name_prefix}RESEND_API_KEY"
}

module "email" {
  source    = "../../modules/email_lambda"
  name      = "dev-email-function"
  image_uri = "${var.email_ecr_repository_uri}:${var.email_function_image_tag}"
  resend_secret = {
    arn        = data.aws_secretsmanager_secret.resend.arn
    kms_key_id = data.aws_secretsmanager_secret.resend.kms_key_id
  }
  email_from = var.email_from
  site_url   = var.email_site_url
}
