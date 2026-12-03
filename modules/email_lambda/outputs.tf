output "invoke_arn" {
  value = aws_lambda_alias.live.arn
}
output "failure_queue_url" {
  value = aws_sqs_queue.failures.url
}
