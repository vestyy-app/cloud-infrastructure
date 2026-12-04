output "bucket_name" {
  description = "Name of the prod assets bucket (static/, listings/, users/ prefixes)."
  value       = module.active_storage.bucket
}

output "bucket_arn" {
  description = "ARN of the prod assets bucket."
  value       = module.active_storage.bucket_arn
}

output "assets_cloudfront_distribution_id" {
  description = "CloudFront distribution serving production public images."
  value       = aws_cloudfront_distribution.assets.id
}

output "assets_url" {
  description = "HTTPS base URL to prepend to public listing/profile image object keys."
  value       = "https://static.vestyy.com"
}

output "image_optimizer_queue_url" {
  description = "URL of the image optimizer SQS queue."
  value       = module.queue.queue_url
}

output "image_optimizer_queue_arn" {
  description = "ARN of the image optimizer SQS queue."
  value       = module.queue.queue_arn
}

output "image_optimizer_dlq_url" {
  description = "URL of the image optimizer dead-letter queue."
  value       = module.queue.dlq_url
}

output "image_optimizer_lambda_name" {
  description = "Name of the image optimizer Lambda."
  value       = module.image_optimizer.lambda_name
}

output "backend_alb_dns_name" {
  description = "Public DNS name of the backend ALB."
  value       = module.backend.alb_dns_name
}

output "backend_url" {
  description = "Public production backend URL through CloudFront."
  value       = "https://${var.backend_domain_name}"
}

output "backend_cloudfront_distribution_id" {
  description = "CloudFront distribution serving the production backend."
  value       = aws_cloudfront_distribution.backend.id
}

output "backend_waf_web_acl_arn" {
  description = "CloudFront-scoped WAF protecting the public production backend."
  value       = aws_wafv2_web_acl.backend.arn
}

output "backend_cloudfront_domain_name" {
  description = "CloudFront DNS target; clients should use backend_url so Host matches the ALB certificate."
  value       = aws_cloudfront_distribution.backend.domain_name
}

output "backend_acm_certificate_arn" {
  description = "Regional ACM certificate used by the backend ALB."
  value       = aws_acm_certificate_validation.backend.certificate_arn
}

output "backend_cloudfront_acm_certificate_arn" {
  description = "ACM certificate in us-east-1 used by CloudFront."
  value       = aws_acm_certificate_validation.backend_edge.certificate_arn
}

output "cognito_user_pool_id" {
  description = "Prod Cognito user pool ID."
  value       = module.cognito.user_pool_id
}

output "cognito_client_id" {
  description = "Prod Cognito app client ID."
  value       = module.cognito.client_id
}

output "cognito_issuer_uri" {
  description = "Prod Cognito OIDC issuer URI (also embedded in the Secrets Manager config secret)."
  value       = module.cognito.issuer_uri
}

output "cognito_jwks_uri" {
  description = "Prod Cognito JWKS URI (also embedded in the Secrets Manager config secret)."
  value       = module.cognito.jwks_uri
}

output "cognito_secret_names" {
  description = "Prod Secrets Manager secret names holding the individual Cognito values (PROD_ prefix)."
  value       = module.cognito.secret_names
}

output "cognito_secret_arns" {
  description = "Map of unprefixed env-var key => prod Secrets Manager secret ARN."
  value       = module.cognito.secret_arns
}

output "service_role_name" {
  description = "Name of the prod EC2 service role (instance profile)."
  value       = module.service_role.role_name
}

output "service_role_arn" {
  description = "ARN of the prod EC2 service role."
  value       = module.service_role.role_arn
}

output "service_role_instance_profile_name" {
  description = "Name of the prod EC2 instance profile."
  value       = module.service_role.instance_profile_name
}

output "backend_asg_name" {
  description = "Name of the backend Auto Scaling Group."
  value       = module.backend.asg_name
}

output "vpc_id" {
  description = "ID of the backend VPC."
  value       = module.backend.vpc_id
}

output "realtime_api_id" {
  description = "Realtime api id."
  value       = module.realtime.api_id
}

output "realtime_api_arn" {
  description = "Realtime api arn."
  value       = module.realtime.api_arn
}

output "realtime_http_endpoint" {
  description = "Realtime http endpoint."
  value       = module.realtime.http_endpoint
}

output "realtime_websocket_endpoint" {
  description = "Realtime websocket endpoint."
  value       = module.realtime.websocket_endpoint
}

output "realtime_namespace_arns" {
  description = "Realtime namespace arns."
  value       = module.realtime.namespace_arns
}

output "realtime_backend_environment" {
  description = "Realtime backend environment."
  value       = module.realtime.backend_environment
}

output "public_parameter_names" {
  description = "Shared infrastructure Parameter Store names (legacy backend group)."
  value       = module.public_parameters.names
}

output "public_parameter_paths" {
  description = "Shared infrastructure configuration paths (legacy backend group)."
  value       = module.public_parameters.paths
}

output "email_lambda_alias_arn" {
  description = "Direct invocation target for transactional email."
  value       = module.email.invoke_arn
}
output "email_failure_queue_url" {
  value = module.email.failure_queue_url
}

output "retained_bucket_name" {
  description = "Old assets bucket retained for manual copying; applications use bucket_name instead."
  value       = module.storage.bucket
}
