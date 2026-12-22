variable "name_prefix" {
  description = "Prefix for resource names in this module."
  type        = string
  default     = "backend"
}

variable "vpc_cidr" {
  description = "CIDR block of the VPC."
  type        = string
  default     = "10.20.0.0/16"
}

variable "availability_zones" {
  description = "AZs to spread public subnets across (must be valid in the chosen region)."
  type        = list(string)
  default     = ["ca-central-1a", "ca-central-1b"]
}

variable "instance_type" {
  description = "EC2 instance type for app instances."
  type        = string
  default     = "t3.small"
}

variable "desired_capacity" {
  description = "Desired ASG size."
  type        = number
  default     = 1
}

variable "min_capacity" {
  description = "Minimum ASG size."
  type        = number
  default     = 1
}

variable "max_capacity" {
  description = "Maximum ASG size."
  type        = number
  default     = 4
}

variable "app_port" {
  description = "Port the Spring Boot app listens on inside the container."
  type        = number
  default     = 8080
}

variable "host_port" {
  description = "Host port to publish the container on (ALB targets this port)."
  type        = number
  default     = 80
}

variable "health_check_path" {
  description = "Unauthenticated Spring Boot readiness endpoint checked by the ALB."
  type        = string
  default     = "/actuator/health/readiness"
}

variable "health_check_matcher" {
  description = "Only a successful readiness response is considered healthy."
  type        = string
  default     = "200"
}

variable "cpu_target_tracking" {
  description = "Target CPU utilization (%%) for ASG target tracking scaling."
  type        = number
  default     = 60
}

variable "acm_certificate_arn" {
  description = "ARN of an ACM certificate for the HTTPS (443) listener. Empty = HTTP only."
  type        = string
  default     = ""
}

variable "https_enabled" {
  description = "Explicit HTTPS switch when the certificate ARN is not known until apply. Null infers it from acm_certificate_arn."
  type        = bool
  default     = null
}

variable "cloudfront_only" {
  description = "Allow only CloudFront origin-facing HTTPS traffic and require the origin verification header."
  type        = bool
  default     = false
}

variable "origin_verify_header" {
  description = "Secret value of X-Vestyy-Origin-Verify sent by our CloudFront distribution."
  type        = string
  default     = null
  sensitive   = true
}

variable "environment_variables" {
  description = "Non-secret environment variables for the app container."
  type        = map(string)
  default     = { AWS_REGION = "ca-central-1" }
}

variable "secret_names" {
  description = "Container environment variable name => Secrets Manager secret name to fetch at boot. Secret values never appear in Terraform or user-data."
  type        = map(string)
  default     = {}

  validation {
    condition     = alltrue([for name in values(var.secret_names) : startswith(name, var.secret_name_prefix)])
    error_message = "Every secret name in secret_names must start with secret_name_prefix."
  }

  validation {
    condition     = alltrue([for env_name in keys(var.secret_names) : can(regex("^[A-Za-z_][A-Za-z0-9_]*$", env_name))])
    error_message = "Every secret_names key must be a valid environment variable name."
  }
}

variable "secret_name_prefix" {
  description = "Environment prefix on secret names that is stripped before exporting, e.g. PROD_ or DEV_."
  type        = string
  default     = ""
}

variable "ecr_repository_url" {
  description = "Full URL of the ECR repository to pull the app image from."
  type        = string
}

variable "image_tag" {
  description = "Required tag of the app image to run on instances."
  type        = string
  nullable    = false

  validation {
    condition     = length(trimspace(var.image_tag)) > 0
    error_message = "image_tag must be set to a non-empty image tag."
  }
}

variable "service_role_name" {
  description = "Name of the IAM instance profile to attach (created by the environment's service_role module)."
  type        = string
}

variable "grafana_cloud" {
  description = "Optional per-instance Alloy collection. Contains only public endpoints, tenant IDs and the secret ARN; never pass a token value."
  type = object({
    metrics_url = string
    metrics_id  = string
    logs_url    = string
    logs_id     = string
    token_arn   = string
    fleet_url   = string
    fleet_id    = string
    environment = optional(string, "unknown")
    otlp = optional(object({
      endpoint    = string
      instance_id = string
    }))
  })
  default = null

  validation {
    condition = var.grafana_cloud == null ? true : (
      can(regex("^https://[^/]+/api/prom/push$", var.grafana_cloud.metrics_url)) &&
      can(regex("^https://[^/]+/loki/api/v1/push$", var.grafana_cloud.logs_url)) &&
      can(regex("^[0-9]+$", var.grafana_cloud.metrics_id)) &&
      can(regex("^[0-9]+$", var.grafana_cloud.logs_id)) &&
      startswith(var.grafana_cloud.token_arn, "arn:") &&
      can(regex("^https://[^/]+$", var.grafana_cloud.fleet_url)) &&
      can(regex("^[0-9]+$", var.grafana_cloud.fleet_id)) &&
      length(trimspace(var.grafana_cloud.environment)) > 0
    )
    error_message = "Grafana requires HTTPS metrics/Loki push URLs, numeric tenant IDs, a secret ARN and Fleet Management URL/tenant ID."
  }

  validation {
    condition = var.grafana_cloud == null ? true : (var.grafana_cloud.otlp == null ? true : (
      can(regex("^https://[^/]+/otlp$", var.grafana_cloud.otlp.endpoint)) &&
      can(regex("^[0-9]+$", var.grafana_cloud.otlp.instance_id))
    ))
    error_message = "OTLP requires an HTTPS endpoint ending in /otlp and a numeric instance ID."
  }
}
