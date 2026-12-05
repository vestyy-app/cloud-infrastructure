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
  mock_resource "aws_appsync_domain_name" {
    override_during = plan
    defaults        = { appsync_domain_name = "test.cloudfront.net" }
  }
  mock_resource "aws_appsync_api" {
    override_during = plan
    defaults = {
      api_id  = "test-api"
      api_arn = "arn:aws:appsync:ca-central-1:123456789012:apis/test-api"
      dns = {
        HTTP     = "test.appsync-api.ca-central-1.amazonaws.com"
        REALTIME = "test.appsync-realtime-api.ca-central-1.amazonaws.com"
      }
    }
  }
}

mock_provider "aws" {
  alias = "us_east_1"

  mock_resource "aws_acm_certificate" {
    override_during = plan
    defaults = {
      region = "us-east-1"
      arn    = "arn:aws:acm:us-east-1:123456789012:certificate/test"
      domain_validation_options = [{
        domain_name           = "appsync.example.com"
        resource_record_name  = "_validation.appsync.example.com"
        resource_record_type  = "CNAME"
        resource_record_value = "_validation.acm-validations.aws"
      }]
    }
  }
}

variables {
  domain_name          = "appsync.example.com"
  hosted_zone_id       = "Z123456789"
  name                 = "test-realtime"
  cognito_user_pool_id = "ca-central-1_test"
  cognito_client_id    = "testclient123"
}

run "private_realtime_configuration" {
  command = plan

  assert {
    condition = (
      aws_appsync_api.this.event_config[0].connection_auth_mode[0].auth_type == "AMAZON_COGNITO_USER_POOLS" &&
      aws_appsync_api.this.event_config[0].default_subscribe_auth_mode[0].auth_type == "AMAZON_COGNITO_USER_POOLS" &&
      aws_appsync_api.this.event_config[0].default_publish_auth_mode[0].auth_type == "AWS_IAM"
    )
    error_message = "Only Cognito clients may connect/subscribe; only IAM publishers may publish."
  }

  assert {
    condition = alltrue([
      for ns in aws_appsync_channel_namespace.this :
      ns.publish_auth_mode[0].auth_type == "AWS_IAM" &&
      ns.subscribe_auth_mode[0].auth_type == "AMAZON_COGNITO_USER_POOLS" &&
      ns.code_handlers == file("${path.module}/handlers/private-subscription.js")
    ]) && toset(keys(aws_appsync_channel_namespace.this)) == toset(["chat", "notifications"])
    error_message = "Both namespaces must enforce private subscriptions and IAM-only publishing."
  }

  assert {
    condition = (
      aws_appsync_api.this.event_config[0].auth_provider[0].cognito_config[0].app_id_client_regex == "^testclient123$" &&
      aws_appsync_api.this.event_config[0].log_config[0].log_level == "ERROR" &&
      aws_cloudwatch_log_group.this.retention_in_days == 7
    )
    error_message = "Restrict the app client and retain only seven days of error logs."
  }
}

run "custom_domain_configuration" {
  command = plan

  assert {
    condition = (
      aws_acm_certificate.events.domain_name == "appsync.example.com" &&
      aws_acm_certificate.events.validation_method == "DNS" &&
      aws_acm_certificate.events.region == "us-east-1" &&
      aws_appsync_domain_name.events.domain_name == "appsync.example.com" &&
      aws_appsync_domain_name_api_association.events.api_id == aws_appsync_api.this.api_id &&
      aws_appsync_domain_name_api_association.events.domain_name == aws_appsync_domain_name.events.domain_name
    )
    error_message = "The custom domain must have a DNS-validated us-east-1 certificate and associate with the Events API."
  }

  assert {
    condition = (
      aws_route53_record.events.zone_id == "Z123456789" &&
      aws_route53_record.events.name == "appsync.example.com" &&
      aws_route53_record.events.type == "CNAME" &&
      aws_route53_record.events.records == toset([aws_appsync_domain_name.events.appsync_domain_name]) &&
      output.http_endpoint == "https://appsync.example.com/event" &&
      output.websocket_endpoint == "wss://appsync.example.com/event/realtime" &&
      output.backend_environment.APPSYNC_EVENTS_HTTP_ENDPOINT == output.http_endpoint
    )
    error_message = "DNS, frontend endpoint outputs, and backend publishing must all use the custom domain."
  }
}
