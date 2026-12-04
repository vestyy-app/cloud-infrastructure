
variable "aws_region" {
  description = "AWS region for all resources."
  type        = string
  default     = "ca-central-1"
}

# --- Storage ---------------------------------------------------------------
variable "bucket_name" {
  description = "Name of the prod assets bucket."
  type        = string
  default     = "vestyy-prod-assets"
}

variable "retained_bucket_name" {
  description = "Existing assets bucket retained at module.storage for manual data copying; not used by applications."
  type        = string
  default     = "vestio-assets"
}

variable "cors_allowed_origins" {
  description = "Origins allowed to make cross-origin requests against the bucket."
  type        = list(string)
  default = [
    "https://vestyy.com",
    "https://www.vestyy.com",
  ]
}

# --- SQS / Lambda (image optimizer) ----------------------------------------
variable "queue_name" {
  description = "Name of the image optimizer SQS queue."
  type        = string
  default     = "listing-processor"
}

variable "queue_visibility_timeout_seconds" {
  description = "Visibility timeout of the optimizer queue. Must be >= Lambda timeout."
  type        = number
  default     = 180
}

variable "image_optimizer_lambda_name" {
  description = "Name of the listing processor Lambda function."
  type        = string
  default     = "listing-processor-function"
}

variable "listing_processor_image_tag" {
  description = "Tag of the listing processor image to deploy. Required in the shared release.tfvars; plan fails if it is missing or empty."
  type        = string
  nullable    = false

  validation {
    condition     = length(trimspace(var.listing_processor_image_tag)) > 0
    error_message = "listing_processor_image_tag must be set to a non-empty image tag."
  }
}

variable "watermark_text" {
  description = "Watermark text applied by the image optimizer Lambda."
  type        = string
  default     = "VESTYY"
}

# --- Cognito ---------------------------------------------------------------
variable "cognito_name" {
  description = "Prefix for Cognito resources (pool '<name>-users', client '<name>-backend')."
  type        = string
  default     = "auth"
}

variable "secret_name_prefix" {
  description = "Prefix for every Secrets Manager secret name. The launch template strips it before injecting env vars."
  type        = string
  default     = "PROD/"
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

# --- backend ALB + ASG ----------------------------------------------
variable "backend_instance_type" {
  description = "EC2 instance type for backend instances."
  type        = string
  default     = "t3.small"
}

variable "backend_desired_capacity" {
  description = "Desired ASG size."
  type        = number
  default     = 1
}

variable "backend_min_capacity" {
  description = "Minimum ASG size."
  type        = number
  default     = 1
}

variable "backend_max_capacity" {
  description = "Maximum ASG size."
  type        = number
  default     = 4
}

variable "backend_image_tag" {
  description = "Required tag of the backend image to run on instances."
  type        = string
  nullable    = false

  validation {
    condition     = length(trimspace(var.backend_image_tag)) > 0
    error_message = "backend_image_tag must be set to a non-empty image tag."
  }
}

variable "backend_vpc_cidr" {
  description = "CIDR block of the backend VPC."
  type        = string
  default     = "10.20.0.0/16"
}

variable "backend_health_check_path" {
  description = "Unauthenticated Spring Boot readiness endpoint checked by the ALB."
  type        = string
  default     = "/actuator/health/readiness"
}

variable "backend_health_check_matcher" {
  description = "Only a successful readiness response is considered healthy."
  type        = string
  default     = "200"
}

variable "backend_domain_name" {
  description = "Production backend hostname served over HTTPS through CloudFront."
  type        = string
  default     = "api.vestyy.com"

  validation {
    condition     = endswith(var.backend_domain_name, ".${var.backend_hosted_zone_name}")
    error_message = "backend_domain_name must be a subdomain of backend_hosted_zone_name."
  }
}

variable "backend_hosted_zone_name" {
  description = "Existing public Route 53 hosted zone; its registration and unrelated DNS records stay externally managed."
  type        = string
  default     = "vestyy.com"
}

variable "backend_waf_rate_limit" {
  description = "WAF per-viewer-IP request limit over a rolling five-minute window; shared NAT clients share this allowance."
  type        = number
  default     = 2000
  nullable    = false

  validation {
    condition     = var.backend_waf_rate_limit >= 10 && var.backend_waf_rate_limit <= 2000000000 && floor(var.backend_waf_rate_limit) == var.backend_waf_rate_limit
    error_message = "backend_waf_rate_limit must be an integer between 10 and 2000000000."
  }
}

variable "backend_environment" {
  description = "Non-secret environment variables for the backend container (BUCKET_NAME and AWS_REGION are added automatically). Secrets are read from Secrets Manager at boot."
  type        = map(string)
  default     = {}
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
