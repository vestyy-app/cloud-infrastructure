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
    condition     = !strcontains(base64decode(aws_launch_template.this.user_data), "install-linux-binary.sh")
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
      fleet_url   = "https://fleet.example.com"
      fleet_id    = "13579"
    }
  }

  assert {
    condition = (
      strcontains(local.alloy_bootstrap, var.grafana_cloud.metrics_url) &&
      strcontains(local.alloy_bootstrap, var.grafana_cloud.logs_url) &&
      strcontains(local.alloy_bootstrap, var.grafana_cloud.fleet_url) &&
      strcontains(local.alloy_bootstrap, "GCLOUD_FM_HOSTED_ID=\"13579\"") &&
      strcontains(local.alloy_bootstrap, "RUN_ALLOY=0") &&
      strcontains(local.alloy_bootstrap, "install-linux-binary.sh") &&
      strcontains(local.alloy_bootstrap, "nohup ./alloy-linux-amd64 run ./config.alloy") &&
      strcontains(local.alloy_bootstrap, var.grafana_cloud.token_arn) &&
      !strcontains(local.alloy_bootstrap, "alloy.service") &&
      !strcontains(local.alloy_bootstrap, "systemctl") &&
      !strcontains(local.alloy_bootstrap, "GRAFANA_ACCESS_POLICY_TOKEN") &&
      !strcontains(local.alloy_bootstrap, "grafana-token") &&
      length(base64decode(aws_launch_template.this.user_data)) < 16384
    )
    error_message = "Use Grafana's binary installer/run flow with Fleet enabled and only the Alloy secret; no custom service or token files."
  }

  assert {
    condition = (
      strcontains(local.alloy_config, "replacement  = constants.hostname") &&
      strcontains(local.alloy_config, "otelcol.processor.resourcedetection \"integrations_node_exporter\"") &&
      strcontains(local.alloy_config, "prometheus.remote_write.metrics_service.receiver") &&
      strcontains(local.alloy_config, "loki.write.grafana_cloud_loki.receiver") &&
      strcontains(local.alloy_config, "loki.source.journal \"default\"") &&
      !strcontains(local.alloy_config, "prometheus.remote_write ") &&
      !strcontains(local.alloy_config, "loki.write ") &&
      !strcontains(local.alloy_config, "local.file ")
    )
    error_message = "Append the supplied Linux integration to the installer's generated destinations without custom collection or duplicate exporters."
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
      fleet_url   = "https://fleet.example.com"
      fleet_id    = "13579"
    }
  }

  expect_failures = [var.grafana_cloud]
}
