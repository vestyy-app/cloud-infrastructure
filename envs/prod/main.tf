# Backend configuration values live in individual PROD-prefixed Secrets Manager
# secrets. The backend launch template fetches them at boot and injects each
# value using the explicitly configured container environment-variable name.
locals {
  backend_environment = merge(
    module.app_config.public_environment,
    module.realtime.backend_environment,
    {
      AWS_REGION                 = var.aws_region
      BUCKET_NAME                = module.active_storage.bucket
      EMAIL_LAMBDA_FUNCTION_NAME = module.email.invoke_arn
    },
    var.backend_environment,
  )
}

# Preserve existing Terraform addresses and the old bucket for manual data copying.
module "storage" {
  source = "../../modules/storage"

  bucket_name                 = var.retained_bucket_name
  cors_allowed_origins        = var.cors_allowed_origins
  cloudfront_distribution_arn = aws_cloudfront_distribution.assets.arn
}

# Active storage: applications and CloudFront use the new bucket immediately.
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
  secret_recovery_window_in_days = 7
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

# EC2 service role for this environment (S3, SQS, Cognito secret read, Cognito
# admin auth). Also used by the frontend service when it gets servers.
module "service_role" {
  source = "../../modules/service_role"

  email_lambda_arn          = module.email.invoke_arn
  name                      = "prod-service-role"
  bucket_arn                = module.active_storage.bucket_arn
  queue_arn                 = module.queue.queue_arn
  secret_read_arns          = module.app_config.secret_read_arns
  cognito_user_pool_arn     = module.cognito.user_pool_arn
  realtime_namespace_arns   = values(module.realtime.namespace_arns)
  public_parameter_arns     = values(module.public_parameters.arns.backend)
  public_parameter_path_arn = module.public_parameters.path_arns.backend
}

module "image_optimizer" {
  source = "../../modules/image_optimizer_lambda"

  name                       = var.image_optimizer_lambda_name
  deployment_environment     = "prod"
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

module "backend" {
  source = "../../modules/backend"

  name_prefix           = "backend"
  vpc_cidr              = var.backend_vpc_cidr
  instance_type         = var.backend_instance_type
  desired_capacity      = var.backend_desired_capacity
  min_capacity          = var.backend_min_capacity
  max_capacity          = var.backend_max_capacity
  ecr_repository_url    = var.backend_ecr_repository_uri
  image_tag             = var.backend_image_tag
  service_role_name     = module.service_role.instance_profile_name
  health_check_path     = var.backend_health_check_path
  health_check_matcher  = var.backend_health_check_matcher
  https_enabled         = true
  acm_certificate_arn   = aws_acm_certificate_validation.backend.certificate_arn
  cloudfront_only       = true
  origin_verify_header  = random_password.backend_origin.result
  environment_variables = local.backend_environment
  secret_names          = module.app_config.secret_names
  secret_name_prefix    = var.secret_name_prefix

  grafana_cloud = {
    metrics_url = "https://prometheus-prod-32-prod-ca-east-0.grafana.net/api/prom/push"
    metrics_id  = "3865881"
    logs_url    = "https://logs-prod-018.grafana.net/loki/api/v1/push"
    logs_id     = "1928608"
    token_arn   = data.aws_secretsmanager_secret.grafana_alloy.arn
    fleet_url   = "https://fleet-management-prod-012.grafana.net"
    fleet_id    = "1970835"
    environment = "prod"
    otlp = {
      endpoint    = "https://otlp-gateway-prod-ca-east-0.grafana.net/otlp"
      instance_id = "1970835"
    }
  }
}

module "realtime" {
  source = "../../modules/realtime"

  providers = {
    aws           = aws
    aws.us_east_1 = aws.us_east_1
  }

  domain_name    = "appsync.vestyy.com"
  hosted_zone_id = data.aws_route53_zone.backend.zone_id

  name                 = "prod-realtime"
  cognito_user_pool_id = module.cognito.user_pool_id
  cognito_client_id    = module.cognito.client_id
  alarm_actions        = var.realtime_alarm_actions
}

module "public_parameters" {
  source = "../../modules/public_parameters"

  environment = "prod"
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
  name      = "prod-email-function"
  image_uri = "${var.email_ecr_repository_uri}:${var.email_function_image_tag}"
  resend_secret = {
    arn        = data.aws_secretsmanager_secret.resend.arn
    kms_key_id = data.aws_secretsmanager_secret.resend.kms_key_id
  }
  email_from = var.email_from
  site_url   = var.email_site_url
}
