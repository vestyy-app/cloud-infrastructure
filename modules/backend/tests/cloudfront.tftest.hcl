mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "ca-central-1" }
  }
  mock_data "aws_ec2_managed_prefix_list" {
    defaults = { id = "pl-1234567890abcdef0" }
  }
}

variables {
  image_tag          = "1.0.0"
  ecr_repository_url = "123456789012.dkr.ecr.ca-central-1.amazonaws.com/vestio/backend"
  service_role_name  = "backend-test"
}

run "cloudfront_cannot_be_bypassed" {
  command = plan

  variables {
    https_enabled        = true
    acm_certificate_arn  = "arn:aws:acm:ca-central-1:123456789012:certificate/11111111-1111-1111-1111-111111111111"
    cloudfront_only      = true
    origin_verify_header = "test-origin-verification-value"
  }

  assert {
    condition = (
      length(aws_security_group_rule.alb_http_in) == 0 &&
      aws_security_group_rule.alb_https_in[0].cidr_blocks == null &&
      toset(aws_security_group_rule.alb_https_in[0].prefix_list_ids) == toset(["pl-1234567890abcdef0"]) &&
      aws_lb_listener.https[0].default_action[0].fixed_response[0].status_code == "403" &&
      toset(one(aws_lb_listener_rule.cloudfront[0].condition).http_header[0].values) == toset([var.origin_verify_header])
    )
    error_message = "Only our CloudFront requests with the secret header may reach the backend."
  }
}

run "legacy_http_module_default" {
  command = plan

  assert {
    condition = (
      length(aws_lb_listener.https) == 0 &&
      length(aws_security_group_rule.alb_http_in) == 1 &&
      length(aws_lb_listener_rule.cloudfront) == 0 &&
      aws_lb_listener.http.default_action[0].type == "forward"
    )
    error_message = "Existing module consumers retain their HTTP behavior unless CloudFront is explicitly enabled."
  }
}
