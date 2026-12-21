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

  mock_resource "aws_wafv2_web_acl" {
    override_during = plan
    defaults = {
      arn = "arn:aws:wafv2:us-east-1:123456789012:global/webacl/prod-backend-edge/12345678-1234-1234-1234-123456789012"
    }
  }
}

mock_provider "random" {}

variables {
  listing_processor_image_tag = "test"
  email_function_image_tag    = "0.1.0"
  backend_image_tag           = "1.0.0"
}

run "alloy_reads_only_its_own_secret" {
  command = plan

  override_data {
    target = data.aws_secretsmanager_secret.grafana_alloy
    values = {
      arn        = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:PROD/GRAFANA_ALLOY_TOKEN-abcdef"
      kms_key_id = null
    }
  }

  assert {
    condition = (
      data.aws_secretsmanager_secret.grafana_alloy.name == "PROD/GRAFANA_ALLOY_TOKEN" &&
      length(jsondecode(aws_iam_role_policy.grafana_alloy.policy).Statement) == 1 &&
      jsondecode(aws_iam_role_policy.grafana_alloy.policy).Statement[0].Action == "secretsmanager:GetSecretValue" &&
      jsondecode(aws_iam_role_policy.grafana_alloy.policy).Statement[0].Resource == data.aws_secretsmanager_secret.grafana_alloy.arn &&
      !contains(values(module.app_config.secret_names), "PROD/GRAFANA_ALLOY_TOKEN") &&
      !contains(values(module.app_config.secret_names), "PROD/GRAFANA_ACCESS_POLICY_TOKEN")
    )
    error_message = "Alloy must read only its named secret, and neither Grafana token may be injected into the app container."
  }
}

run "alloy_kms_decryption_is_scoped_to_its_secret" {
  command = plan

  override_data {
    target = data.aws_secretsmanager_secret.grafana_alloy
    values = {
      arn        = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:PROD/GRAFANA_ALLOY_TOKEN-abcdef"
      kms_key_id = "arn:aws:kms:ca-central-1:123456789012:key/11111111-1111-4111-8111-111111111111"
    }
  }

  override_data {
    target = data.aws_kms_key.grafana_alloy[0]
    values = {
      arn = "arn:aws:kms:ca-central-1:123456789012:key/11111111-1111-4111-8111-111111111111"
    }
  }

  assert {
    condition = (
      length(jsondecode(aws_iam_role_policy.grafana_alloy.policy).Statement) == 2 &&
      jsondecode(aws_iam_role_policy.grafana_alloy.policy).Statement[1].Action == "kms:Decrypt" &&
      jsondecode(aws_iam_role_policy.grafana_alloy.policy).Statement[1].Resource == data.aws_kms_key.grafana_alloy[0].arn &&
      jsondecode(aws_iam_role_policy.grafana_alloy.policy).Statement[1].Condition.StringEquals["kms:EncryptionContext:SecretARN"] == data.aws_secretsmanager_secret.grafana_alloy.arn
    )
    error_message = "KMS permissions must name the encryption key and restrict decryption to the Alloy secret context."
  }
}

run "assets_domain_https" {
  command = plan

  assert {
    condition = (
      output.bucket_name == "vestyy-prod-assets" &&
      output.retained_bucket_name == "vestio-assets"
    )
    error_message = "Use the new assets bucket while retaining the old bucket for manual data copying."
  }

  assert {
    condition = (
      aws_cloudfront_distribution.assets.enabled &&
      aws_cloudfront_distribution.assets.aliases == toset(["static.vestyy.com"]) &&
      aws_acm_certificate.assets_edge.domain_name == "static.vestyy.com" &&
      aws_acm_certificate.assets_edge.validation_method == "DNS" &&
      aws_cloudfront_distribution.assets.viewer_certificate[0].ssl_support_method == "sni-only" &&
      aws_cloudfront_distribution.assets.viewer_certificate[0].minimum_protocol_version == "TLSv1.2_2021" &&
      toset(keys(aws_route53_record.assets)) == toset(["A", "AAAA"]) &&
      alltrue([for record in aws_route53_record.assets : record.name == "static.vestyy.com"]) &&
      output.assets_url == "https://static.vestyy.com"
    )
    error_message = "Always serve production assets through static.vestyy.com with validated TLS and IPv4/IPv6 DNS aliases."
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
      aws_cloudfront_distribution.backend.enabled &&
      aws_cloudfront_distribution.backend.is_ipv6_enabled &&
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

run "backend_waf_protection" {
  command = plan

  assert {
    condition = (
      aws_wafv2_web_acl.backend.scope == "CLOUDFRONT" &&
      aws_cloudfront_distribution.backend.web_acl_id == aws_wafv2_web_acl.backend.arn &&
      length(aws_wafv2_web_acl.backend.default_action[0].allow) == 1 &&
      aws_wafv2_web_acl.backend.visibility_config[0].cloudwatch_metrics_enabled &&
      !aws_wafv2_web_acl.backend.visibility_config[0].sampled_requests_enabled
    )
    error_message = "Public backend traffic must pass through a CloudFront WAF with metrics and no sampled payload retention."
  }

  assert {
    condition = toset([
      for rule in aws_wafv2_web_acl.backend.rule :
      one(rule.statement[0].managed_rule_group_statement).name
      if length(rule.statement[0].managed_rule_group_statement) > 0
      ]) == toset([
      "AWSManagedRulesCommonRuleSet",
      "AWSManagedRulesKnownBadInputsRuleSet",
      "AWSManagedRulesAmazonIpReputationList",
      ]) && alltrue([
      for rule in aws_wafv2_web_acl.backend.rule : length(rule.override_action[0].none) == 1
      if length(rule.statement[0].managed_rule_group_statement) > 0
    ])
    error_message = "Enforce AWS common, known-bad-input and IP reputation rule groups."
  }

  assert {
    condition = one([
      for rule in aws_wafv2_web_acl.backend.rule : (
        toset([for override in rule.statement[0].managed_rule_group_statement[0].rule_action_override : override.name]) == toset(["SizeRestrictions_BODY", "GenericLFI_BODY"]) &&
        alltrue([for override in rule.statement[0].managed_rule_group_statement[0].rule_action_override : length(override.action_to_use[0].count) == 1])
      ) if rule.name == "AWSManagedRulesCommonRuleSet"
    ])
    error_message = "Allow legitimate payloads above 8 KiB while retaining other managed protections."
  }

  assert {
    condition = one([
      for rule in aws_wafv2_web_acl.backend.rule : (
        rule.priority == 11 && length(rule.action[0].block) == 1 &&
        !rule.visibility_config[0].sampled_requests_enabled &&
        length(rule.statement[0].and_statement[0].statement) == 2 &&
        one(flatten([for s in rule.statement[0].and_statement[0].statement : s.label_match_statement])).key == "awswaf:managed:aws:core-rule-set:GenericLFI_Body" &&
        one(flatten([for s in rule.statement[0].and_statement[0].statement : s.label_match_statement])).scope == "LABEL" &&
        length(one(flatten([for s in rule.statement[0].and_statement[0].statement : s.not_statement])).statement[0].and_statement[0].statement) == 3 &&
        toset([for s in one(flatten([for s in rule.statement[0].and_statement[0].statement : s.not_statement])).statement[0].and_statement[0].statement : s.regex_match_statement[0].regex_string]) == toset([
          local.backend_listing_upload_path, local.backend_listing_upload_method, local.backend_listing_upload_content_type
        ]) &&
        alltrue([for s in one(flatten([for s in rule.statement[0].and_statement[0].statement : s.not_statement])).statement[0].and_statement[0].statement : (
          s.regex_match_statement[0].regex_string == local.backend_listing_upload_path ? length(s.regex_match_statement[0].field_to_match[0].uri_path) == 1 && one(s.regex_match_statement[0].text_transformation).type == "NONE" :
          s.regex_match_statement[0].regex_string == local.backend_listing_upload_method ? length(s.regex_match_statement[0].field_to_match[0].method) == 1 && one(s.regex_match_statement[0].text_transformation).type == "NONE" :
          one(s.regex_match_statement[0].field_to_match[0].single_header).name == "content-type" && one(s.regex_match_statement[0].text_transformation).type == "LOWERCASE"
        )])
      ) if rule.name == "GenericLFIBodyExceptListingImages"
    ])
    error_message = "Reapply LFI body blocking after the common rules; exempt only multipart POST/PUT listing image routes, with all other managed rules enforced."
  }

  assert {
    condition = alltrue([for example in [
      { path = "/api/listings/b7a94e25-e917-4a3f-b9d5-e8e276ffbaec/assets", method = "POST", content_type = "multipart/form-data; boundary=test", exempt = true },
      { path = "/api/listings/b7a94e25-e917-4a3f-b9d5-e8e276ffbaec/assets", method = "PUT", content_type = "Multipart/Form-Data; boundary=test", exempt = true },
      { path = "/api/listings/b7a94e25-e917-4a3f-b9d5-e8e276ffbaec/assets", method = "GET", content_type = "multipart/form-data; boundary=test", exempt = false },
      { path = "/api/listings/b7a94e25-e917-4a3f-b9d5-e8e276ffbaec/assets", method = "POST", content_type = "application/json", exempt = false },
      { path = "/api/listings/b7a94e25-e917-4a3f-b9d5-e8e276ffbaec/assets", method = "POST", content_type = "multipart/form-data-evil; boundary=test", exempt = false },
      { path = "/api/listings", method = "POST", content_type = "multipart/form-data; boundary=test", exempt = false },
      { path = "/api/listings/not-a-uuid/assets", method = "POST", content_type = "multipart/form-data; boundary=test", exempt = false },
      { path = "/api/listings/b7a94e25-e917-4a3f-b9d5-e8e276ffbaec/assets/extra", method = "POST", content_type = "multipart/form-data; boundary=test", exempt = false },
      { path = "/api/auth/login", method = "POST", content_type = "multipart/form-data; boundary=test", exempt = false },
      ] : (
      length(regexall(local.backend_listing_upload_path, example.path)) > 0 &&
      length(regexall(local.backend_listing_upload_method, example.method)) > 0 &&
      length(regexall(local.backend_listing_upload_content_type, lower(example.content_type))) > 0
    ) == example.exempt])
    error_message = "The LFI exception must match listing image uploads without exempting JSON, other routes, methods, or malformed paths."
  }

  assert {
    condition = alltrue([
      for rule in aws_wafv2_web_acl.backend.rule : (
        rule.statement[0].rate_based_statement[0].aggregate_key_type == "IP" &&
        rule.statement[0].rate_based_statement[0].limit == 2000 &&
        rule.statement[0].rate_based_statement[0].evaluation_window_sec == 300 &&
        length(rule.action[0].block) == 1
      ) if rule.name == "RateLimitPerIP"
    ]) && length([for rule in aws_wafv2_web_acl.backend.rule : rule if rule.name == "RateLimitPerIP"]) == 1
    error_message = "Block excessive traffic per viewer IP over a five-minute window."
  }
}

run "backend_waf_custom_rate_limit" {
  command = plan

  variables {
    backend_waf_rate_limit = 5000
  }

  assert {
    condition = one([
      for rule in aws_wafv2_web_acl.backend.rule : rule.statement[0].rate_based_statement[0].limit
      if rule.name == "RateLimitPerIP"
    ]) == 5000
    error_message = "Honor the configured backend rate limit."
  }
}

run "backend_waf_invalid_rate_limit" {
  command = plan

  variables {
    backend_waf_rate_limit = 0
  }

  expect_failures = [var.backend_waf_rate_limit]
}

