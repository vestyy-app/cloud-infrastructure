# CloudFront-scoped WAF resources must use us-east-1, regardless of ALB region.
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
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "prod-backend-common-rules"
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
