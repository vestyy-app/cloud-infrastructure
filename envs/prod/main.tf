# Backend configuration values live in individual PROD-prefixed Secrets Manager
# secrets. The backend launch template fetches them at boot and injects each
# value using the explicitly configured container environment-variable name.
locals {
  backend_environment = merge(
    module.app_config.public_environment,
    module.realtime.backend_environment,
    {
      AWS_REGION  = var.aws_region
      BUCKET_NAME = module.storage.bucket
    },
    var.backend_environment,
  )
}

module "storage" {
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
  external_secrets             = var.external_secrets
  assets_bucket_name           = module.storage.bucket
  image_optimization_queue_url = module.queue.queue_url
}

# EC2 service role for this environment (S3, SQS, Cognito secret read, Cognito
# admin auth). Also used by the vestio-frontend service when it gets servers.
module "service_role" {
  source = "../../modules/service_role"

  name                      = "vestio-prod-service-role"
  bucket_arn                = module.storage.bucket_arn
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
  image_uri                  = "${var.image_optimizer_ecr_repository_uri}:${var.image_optimizer_image_tag}"
  bucket_name                = module.storage.bucket
  bucket_arn                 = module.storage.bucket_arn
  queue_url                  = module.queue.queue_url
  queue_arn                  = module.queue.queue_arn
  watermark_text             = var.watermark_text
  environment_variables      = merge(module.app_config.public_environment, module.realtime.backend_environment)
  notification_namespace_arn = module.realtime.namespace_arns["notifications"]
  primary_jdbc_secret        = module.app_config.primary_jdbc_secret
}

module "backend" {
  source = "../../modules/backend"

  name_prefix           = "vestio-backend"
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
}

module "realtime" {
  source = "../../modules/realtime"

  name                 = "vestio-prod-realtime"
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
      { AWS_REGION = var.aws_region },
    )
  }
}
