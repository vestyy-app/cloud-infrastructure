# CloudFront-scoped WAF resources must use us-east-1, regardless of ALB region.
locals {
  backend_listing_upload_path         = "^/api/listings/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/assets$"
  backend_listing_upload_method       = "^(POST|PUT)$"
  backend_listing_upload_content_type = "^multipart/form-data;[ \\t]*boundary="
}

resource "aws_wafv2_web_acl" "backend" {
  provider = aws.us_east_1

  name        = "prod-backend-edge"
  description = "Protect the public production API before requests reach the ALB"
  scope       = "CLOUDFRONT"

  default_action {
    allow {}
  }

  rule {
    name     = "RateLimitPerIP"
    priority = 0

    action {
      block {}
    }

    statement {
      rate_based_statement {
        aggregate_key_type    = "IP"
        limit                 = var.backend_waf_rate_limit
        evaluation_window_sec = 300
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "prod-backend-rate-limit"
      sampled_requests_enabled   = false
    }
  }

  rule {
    name     = "AWSManagedRulesCommonRuleSet"
    priority = 10

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"

        # Profile images and API payloads can legitimately exceed 8 KiB.
        # Keep inspecting bodies, but do not block solely on this size rule.
        rule_action_override {
          name = "SizeRestrictions_BODY"
          action_to_use {
            count {}
          }
        }

        # Binary image bytes can resemble traversal strings. Reapply this
        # rule's block below, with an exception only for listing image uploads.
        rule_action_override {
          name = "GenericLFI_BODY"
          action_to_use {
            count {}
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "prod-backend-common-rules"
      sampled_requests_enabled   = false
    }
  }

  rule {
    name     = "GenericLFIBodyExceptListingImages"
    priority = 11

    action {
      block {}
    }

    statement {
      and_statement {
        statement {
          label_match_statement {
            scope = "LABEL"
            key   = "awswaf:managed:aws:core-rule-set:GenericLFI_Body"
          }
        }
        statement {
          not_statement {
            statement {
              and_statement {
                statement {
                  regex_match_statement {
                    regex_string = local.backend_listing_upload_path
                    field_to_match {
                      uri_path {}
                    }
                    text_transformation {
                      priority = 0
                      type     = "NONE"
                    }
                  }
                }
                statement {
                  regex_match_statement {
                    regex_string = local.backend_listing_upload_method
                    field_to_match {
                      method {}
                    }
                    text_transformation {
                      priority = 0
                      type     = "NONE"
                    }
                  }
                }
                statement {
                  regex_match_statement {
                    regex_string = local.backend_listing_upload_content_type
                    field_to_match {
                      single_header {
                        name = "content-type"
                      }
                    }
                    text_transformation {
                      priority = 0
                      type     = "LOWERCASE"
                    }
                  }
                }
              }
            }
          }
        }
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "prod-backend-lfi-body-except-listing-images"
      sampled_requests_enabled   = false
    }
  }

  dynamic "rule" {
    for_each = {
      AWSManagedRulesKnownBadInputsRuleSet  = 20
      AWSManagedRulesAmazonIpReputationList = 30
    }

    content {
      name     = rule.key
      priority = rule.value

      override_action {
        none {}
      }

      statement {
        managed_rule_group_statement {
          name        = rule.key
          vendor_name = "AWS"
        }
      }

      visibility_config {
        cloudwatch_metrics_enabled = true
        metric_name                = "prod-backend-${rule.key}"
        sampled_requests_enabled   = false
      }
    }
  }

  # Publish counters without retaining sampled authentication/API payloads.
  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "prod-backend-edge"
    sampled_requests_enabled   = false
  }
}
