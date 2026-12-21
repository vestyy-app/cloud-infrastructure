mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "ca-central-1" }
  }
}

variables {
  image_tag          = "1.0.0"
  ecr_repository_url = "123456789012.dkr.ecr.ca-central-1.amazonaws.com/vestyy/backend"
  service_role_name  = "backend-test"
}

run "alloy_is_opt_in" {
  command = plan

  assert {
    condition     = !strcontains(base64decode(aws_launch_template.this.user_data), "vestyy-alloy-setup")
    error_message = "Other backend module consumers must not install Alloy without connection configuration."
  }
}

run "collect_local_host_and_logs_with_separate_credentials" {
  command = plan

  variables {
    grafana_cloud = {
      metrics_url = "https://metrics.example.com/api/prom/push"
      metrics_id  = "12345"
      logs_url    = "https://logs.example.com/loki/api/v1/push"
      logs_id     = "67890"
      token_arn   = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:PROD/GRAFANA_ALLOY_TOKEN-abcdef"
      environment = "prod"
    }
  }

  assert {
    condition = (
      strcontains(local.alloy_config, var.grafana_cloud.metrics_url) &&
      strcontains(local.alloy_config, var.grafana_cloud.logs_url) &&
      strcontains(local.alloy_config, "username = \"12345\"") &&
      strcontains(local.alloy_config, "username = \"67890\"") &&
      strcontains(local.alloy_config, "scrape_interval = \"60s\"") &&
      strcontains(local.alloy_config, "is_secret = true") &&
      !strcontains(local.alloy_config, "remotecfg")
    )
    error_message = "Use distinct metrics/logs tenants, local secret loading, 60s metrics and Terraform-owned configuration."
  }

  assert {
    condition = (
      strcontains(local.alloy_config, "replacement  = constants.hostname") &&
      strcontains(local.alloy_config, "otelcol.processor.resourcedetection \"integrations_node_exporter\"") &&
      strcontains(local.alloy_config, "otelcol.exporter.prometheus \"integrations_node_exporter\"") &&
      strcontains(local.alloy_config, "prometheus.remote_write.metrics_service.receiver") &&
      strcontains(local.alloy_config, "loki.write.grafana_cloud_loki.receiver") &&
      strcontains(local.alloy_config, "loki.source.journal \"default\"") &&
      strcontains(local.alloy_config, "ec2_instance_id = sys.env(\"ALLOY_INSTANCE_ID\")") &&
      strcontains(local.alloy_bootstrap, "usermod -a -G adm,systemd-journal alloy") &&
      !strcontains(local.alloy_config, "prometheus.scrape \"host\"")
    )
    error_message = "Use the supplied integration pipeline and journal access, connected to our authenticated destinations without duplicate host scraping."
  }

  assert {
    condition = (
      strcontains(base64decode(aws_launch_template.this.user_data), var.grafana_cloud.token_arn) &&
      strcontains(base64decode(aws_launch_template.this.user_data), "systemctl enable --now --no-block vestyy-alloy-setup") &&
      !strcontains(base64decode(aws_launch_template.this.user_data), "GRAFANA_ACCESS_POLICY_TOKEN") &&
      strcontains(local.alloy_config, "/var/log/backend/app.log") &&
      strcontains(local.alloy_config, "/var/log/cloud-init-output.log") &&
      strcontains(local.alloy_config, "stage.multiline") &&
      length(base64decode(aws_launch_template.this.user_data)) < 16384
    )
    error_message = "Install Alloy independently with only its own secret ARN, both log sources and multiline processing, within EC2's user-data limit."
  }
}

run "reject_insecure_ingestion" {
  command = plan

  variables {
    grafana_cloud = {
      metrics_url = "http://metrics.example.com/api/prom/push"
      metrics_id  = "12345"
      logs_url    = "https://logs.example.com/loki/api/v1/push"
      logs_id     = "67890"
      token_arn   = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:PROD/GRAFANA_ALLOY_TOKEN-abcdef"
      environment = "prod"
    }
  }

  expect_failures = [var.grafana_cloud]
}
