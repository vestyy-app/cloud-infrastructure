# Plan-only tests: no AWS resources or remote state are changed.
mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "ca-central-1" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_data "aws_partition" {
    defaults = { partition = "aws" }
  }
  mock_data "aws_iam_policy_document" {
    defaults = { json = "{\"Version\":\"2012-10-17\",\"Statement\":[]}" }
  }
  mock_data "aws_secretsmanager_secret" {
    defaults = {
      arn        = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:PROD/PRIMARY_JDBC_URL-test"
      kms_key_id = null
    }
  }
}

mock_provider "aws" {
  alias = "us_east_1"
}

mock_provider "random" {}

variables {
  image_optimizer_image_tag = "test"
}

run "managed_backend_https" {
  command = plan

  assert {
    condition = (
      aws_acm_certificate.backend.domain_name == "api.vestyy.com" &&
      aws_acm_certificate.backend_edge.domain_name == "api.vestyy.com" &&
      aws_acm_certificate.backend.validation_method == "DNS" &&
      aws_acm_certificate.backend_edge.validation_method == "DNS" &&
      aws_route53_record.backend_certificate_validation.zone_id == data.aws_route53_zone.backend.zone_id
    )
    error_message = "Provision both certificates with a single shared ACM validation CNAME."
  }

  assert {
    condition = (
      aws_cloudfront_distribution.backend.aliases == toset(["api.vestyy.com"]) &&
      one(aws_cloudfront_distribution.backend.origin).custom_origin_config[0].origin_protocol_policy == "https-only" &&
      aws_cloudfront_distribution.backend.default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https" &&
      aws_cloudfront_distribution.backend.default_cache_behavior[0].allowed_methods == toset(["DELETE", "GET", "HEAD", "OPTIONS", "PATCH", "POST", "PUT"]) &&
      data.aws_cloudfront_cache_policy.backend.name == "Managed-CachingDisabled" &&
      data.aws_cloudfront_origin_request_policy.backend.name == "Managed-AllViewer" &&
      alltrue([for error in aws_cloudfront_distribution.backend.custom_error_response : error.error_caching_min_ttl == 0])
    )
    error_message = "Require HTTPS on both hops, forward API credentials/methods, and disable response/error caching."
  }

  assert {
    condition = (
      toset(keys(aws_route53_record.backend)) == toset(["A", "AAAA"]) &&
      alltrue([for record in aws_route53_record.backend : record.name == "api.vestyy.com"]) &&
      output.backend_url == "https://api.vestyy.com"
    )
    error_message = "Publish only the production API hostname for IPv4 and IPv6."
  }
}

