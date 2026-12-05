output "api_id" {
  description = "AppSync Events API ID."
  value       = aws_appsync_api.this.api_id
}

output "api_arn" {
  description = "AppSync Events API ARN."
  value       = aws_appsync_api.this.api_arn
}

output "http_endpoint" {
  depends_on  = [aws_route53_record.events]
  description = "IAM-signed HTTP publishing endpoint, including /event."
  value       = "https://${var.domain_name}/event"
}

output "websocket_endpoint" {
  depends_on  = [aws_route53_record.events]
  description = "Cognito-authenticated WebSocket endpoint, including /event/realtime."
  value       = "wss://${var.domain_name}/event/realtime"
}

output "namespace_arns" {
  description = "Namespace ARNs keyed by chat and notifications."
  value       = { for name, namespace in aws_appsync_channel_namespace.this : name => namespace.channel_namespace_arn }
}

output "backend_environment" {
  depends_on  = [aws_route53_record.events]
  description = "Non-secret publishing configuration for the backend."
  value = {
    APPSYNC_EVENTS_HTTP_ENDPOINT = "https://${var.domain_name}/event"
    APPSYNC_EVENTS_REGION        = data.aws_region.current.region
  }
}
