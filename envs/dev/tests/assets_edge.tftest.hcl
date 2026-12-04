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
      arn        = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:DEV/PRIMARY_JDBC_URL-test"
      kms_key_id = null
    }
  }
}

mock_provider "aws" {
  alias = "us_east_1"
}

variables {
  listing_processor_image_tag = "test"
  email_function_image_tag    = "0.1.0"
  backend_image_tag           = "1.0.0"
}

run "assets_domain_https" {
  command = plan

  assert {
    condition = (
      output.bucket_name == "vestyy-dev-assets" &&
      output.retained_bucket_name == "vestio-dev-assets" &&
      output.previous_bucket_name == "dev-assets-187692046882-ca-central-1"
    )
    error_message = "Use the new assets bucket while retaining the old bucket for manual data copying."
  }

  assert {
    condition = (
      aws_cloudfront_distribution.assets.enabled &&
      aws_cloudfront_distribution.assets.aliases == toset(["dev.static.vestyy.com"]) &&
      aws_acm_certificate.assets_edge.domain_name == "dev.static.vestyy.com" &&
      aws_acm_certificate.assets_edge.validation_method == "DNS" &&
      aws_cloudfront_distribution.assets.viewer_certificate[0].ssl_support_method == "sni-only" &&
      aws_cloudfront_distribution.assets.viewer_certificate[0].minimum_protocol_version == "TLSv1.2_2021" &&
      toset(keys(aws_route53_record.assets)) == toset(["A", "AAAA"]) &&
      alltrue([for record in aws_route53_record.assets : record.name == "dev.static.vestyy.com"]) &&
      output.assets_url == "https://dev.static.vestyy.com"
    )
    error_message = "Always serve dev assets through dev.static.vestyy.com with validated TLS and IPv4/IPv6 DNS aliases."
  }

  assert {
    condition = (
      aws_cloudfront_origin_access_control.assets.signing_behavior == "always" &&
      aws_cloudfront_origin_access_control.assets.signing_protocol == "sigv4" &&
      aws_cloudfront_distribution.assets.default_cache_behavior[0].allowed_methods == toset(["GET", "HEAD"]) &&
      aws_cloudfront_distribution.assets.default_cache_behavior[0].viewer_protocol_policy == "redirect-to-https" &&
      aws_cloudfront_cache_policy.assets.min_ttl == 0 &&
      aws_cloudfront_cache_policy.assets.parameters_in_cache_key_and_forwarded_to_origin[0].headers_config[0].headers[0].items == toset(["Origin"])
    )
    error_message = "Require signed S3 access, HTTPS image reads, and CORS-aware caching."
  }
}

