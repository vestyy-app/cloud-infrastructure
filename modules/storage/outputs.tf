output "bucket" {
  description = "Name of the assets bucket."
  value       = aws_s3_bucket.this.bucket
}

output "bucket_arn" {
  description = "ARN of the assets bucket."
  value       = aws_s3_bucket.this.arn
}

output "bucket_regional_domain_name" {
  description = "Regional S3 endpoint for the CloudFront origin."
  value       = aws_s3_bucket.this.bucket_regional_domain_name
}
