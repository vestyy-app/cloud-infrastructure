variable "aws_region" {
  description = "AWS region for all resources."
  type        = string
  default     = "ca-central-1"
}

# --- Storage (single bucket, static/ listings/ users/ prefixes) -----------
variable "bucket_name" {
  description = "Name of the dev assets bucket."
  type        = string
  default     = "vestyy-dev-assets"
}

variable "previous_bucket_name" {
  description = "Previously provisioned numbered dev bucket, retained for manual data copying."
  type        = string
  default     = "dev-assets-187692046882-ca-central-1"
}

variable "retained_bucket_name" {
  description = "Existing assets bucket retained at module.storage for manual data copying; not used by applications."
  type        = string
  default     = "vestio-dev-assets"
}

variable "cors_allowed_origins" {
  description = "Origins allowed to make cross-origin requests against the bucket."
  type        = list(string)
  default = [
    "http://localhost:3000",
    "https://dev.vestyy.com",
  ]
}

# --- SQS / Lambda (image optimizer) ----------------------------------------
variable "queue_name" {
  description = "Name of the dev image optimizer SQS queue."
  type        = string
  default     = "dev-listing-processor"
}

variable "queue_visibility_timeout_seconds" {
  description = "Visibility timeout of the optimizer queue. Must be >= Lambda timeout."
  type        = number
  default     = 180
}

variable "image_optimizer_lambda_name" {
  description = "Name of the dev listing processor Lambda function."
  type        = string
  default     = "dev-listing-processor-function"
}

variable "listing_processor_image_tag" {
  description = "Tag of the listing processor image to deploy. Required in tfvars; plan fails if it is missing or empty."
  type        = string
  nullable    = false

  validation {
    condition     = length(trimspace(var.listing_processor_image_tag)) > 0
    error_message = "listing_processor_image_tag must be set in tfvars to a non-empty image tag."
  }
}

variable "watermark_text" {
  description = "Watermark text applied by the image optimizer Lambda."
  type        = string
  default     = "VESTYY-DEV"
}

# --- Cognito ---------------------------------------------------------------
variable "cognito_name" {
  description = "Prefix for Cognito resources (pool \"<name>-users\", client \"<name>-backend\")."
  type        = string
  default     = "dev-auth"
}

variable "secret_name_prefix" {
  description = "Prefix for every Secrets Manager secret name. The launch template strips it before injecting env vars."
  type        = string
  default     = "DEV/"
}

variable "external_secrets" {
  description = <<-EOT
    Secrets that already exist in Secrets Manager, keyed by container
    environment-variable name. Values are unprefixed secret keys; the
    secret_name_prefix is added automatically.

    Terraform-created secrets (Cognito) are defined in modules/app_config.
    PRIMARY_JDBC_URL must exist before apply or the plan fails.
  EOT
  type        = map(string)
  default = {
    PRIMARY_JDBC_URL = "PRIMARY_JDBC_URL"
  }
}

# Release tracking only: dev does not provision backend servers.
variable "backend_image_tag" {
  description = "Released backend image tag tracked by dev. Production promotion sets backend_image_tag separately in prod."
  type        = string
  nullable    = false

  validation {
    condition     = can(regex("^(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)\\.(0|[1-9][0-9]*)$", var.backend_image_tag))
    error_message = "backend_image_tag must be a released semantic version such as 1.20.0."
  }
}

# --- Shared ECR repositories (manually managed) ---------------------------

variable "backend_ecr_repository_uri" {
  description = "Full URI of the shared backend ECR repository."
  type        = string
  default     = "187692046882.dkr.ecr.ca-central-1.amazonaws.com/vestyy/backend"
}

variable "image_optimizer_ecr_repository_uri" {
  description = "Full URI of the shared listing processor ECR repository."
  type        = string
  default     = "187692046882.dkr.ecr.ca-central-1.amazonaws.com/vestyy/listing-processor-function"
}

variable "realtime_alarm_actions" {
  description = "Existing SNS topic ARNs for realtime alarm/recovery notifications. Empty means CloudWatch alarms only."
  type        = list(string)
  default     = []
}

variable "backend_environment" {
  description = "Additional non-secret backend variables stored in Parameter Store for local/dev runs. Never include secret values."
  type        = map(string)
  default     = {}
}

variable "email_function_image_tag" {
  description = "Required released email Lambda image tag; publish this image before applying."
  type        = string
  nullable    = false
  validation {
    condition     = can(regex("^[0-9]+\\.[0-9]+\\.[0-9]+$", var.email_function_image_tag))
    error_message = "email_function_image_tag must be a released semantic version."
  }
}
variable "email_ecr_repository_uri" {
  type    = string
  default = "187692046882.dkr.ecr.ca-central-1.amazonaws.com/vestyy/email-function"
}
variable "email_from" {
  type    = string
  default = "Vestyy <onboarding@vestyy.com>"
}
variable "email_site_url" {
  type    = string
  default = "https://vestyy.com"
}
