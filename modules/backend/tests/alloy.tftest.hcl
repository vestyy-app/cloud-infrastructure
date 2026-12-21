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
      environment = "prod"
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
      strcontains(local.alloy_config, "log_type = \"application\"") &&
      strcontains(local.alloy_config, "replacement  = \"system\"") &&
      strcontains(local.alloy_config, "/var/log/backend/app.log") &&
      strcontains(local.alloy_config, "stage.multiline") &&
      strcontains(local.alloy_config, "format            = \"RFC3339Nano\"") &&
      strcontains(local.alloy_config, "log_type = \"bootstrap\"") &&
      strcontains(local.alloy_config, "/var/log/cloud-init-output.log") &&
      !strcontains(base64decode(aws_launch_template.this.user_data), "amazon-cloudwatch-agent") &&
      !strcontains(local.alloy_config, "prometheus.remote_write ") &&
      !strcontains(local.alloy_config, "loki.write ") &&
      !strcontains(local.alloy_config, "local.file ")
    )
    error_message = "Append the supplied Linux integration to the installer's generated destinations with separate system, application and bootstrap streams and no duplicate exporters."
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
      environment = "prod"
    }
  }

  expect_failures = [var.grafana_cloud]
}

run "continue_logs_and_metrics_without_tracing" {
  command = plan

  variables {
    grafana_cloud = {
      metrics_url = "https://metrics.example.com/api/prom/push"
      metrics_id  = "12345"
      logs_url    = "https://logs.example.com/loki/api/v1/push"
      logs_id     = "67890"
      token_arn   = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:PROD/GRAFANA_ALLOY_TOKEN-abcdef"
      environment = "prod"
      fleet_url   = "https://fleet.example.com"
      fleet_id    = "13579"
    }
  }

  assert {
    condition = (
      !strcontains(local.otel_config, "otelcol.receiver.otlp") &&
      !strcontains(base64decode(aws_launch_template.this.user_data), "--add-host") &&
      !strcontains(base64decode(aws_launch_template.this.user_data), "OTEL_SDK_DISABLED")
    )
    error_message = "Existing metrics/logs-only configurations must not inject an OTLP endpoint or change container networking."
  }
}

run "continue_browser_traces_through_private_collector" {
  command = plan

  variables {
    grafana_cloud = {
      metrics_url = "https://metrics.example.com/api/prom/push"
      metrics_id  = "12345"
      logs_url    = "https://logs.example.com/loki/api/v1/push"
      logs_id     = "67890"
      token_arn   = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:PROD/GRAFANA_ALLOY_TOKEN-abcdef"
      environment = "prod"
      fleet_url   = "https://fleet.example.com"
      fleet_id    = "13579"
      otlp = {
        endpoint    = "https://otlp.example.com/otlp"
        instance_id = "13579"
      }
    }
  }

  assert {
    condition = (
      strcontains(local.otel_config, "otelcol.receiver.otlp") &&
      strcontains(local.otel_config, "endpoint = sys.env(\"ALLOY_OTLP_LISTEN_ADDRESS\")") &&
      strcontains(local.otel_config, "username = \"13579\"") &&
      strcontains(local.otel_config, var.grafana_cloud.otlp.endpoint) &&
      strcontains(local.otel_config, "auth     = otelcol.auth.basic.backend.handler") &&
      !strcontains(local.otel_config, "0.0.0.0:4318") &&
      !strcontains(local.otel_config, "grpc {")
    )
    error_message = "Receive HTTP traces on the Docker bridge only and export using the OTLP tenant and local secret."
  }

  assert {
    condition = (
      strcontains(base64decode(aws_launch_template.this.user_data), "--add-host=host.docker.internal:host-gateway") &&
      strcontains(base64decode(aws_launch_template.this.user_data), "OTEL_EXPORTER_OTLP_ENDPOINT=\"http://host.docker.internal:4318\"") &&
      strcontains(base64decode(aws_launch_template.this.user_data), "OTEL_SDK_DISABLED=\"false\"") &&
      strcontains(base64decode(aws_launch_template.this.user_data), "OTEL_TRACES_SAMPLER=\"parentbased_always_on\"") &&
      strcontains(base64decode(aws_launch_template.this.user_data), "OTEL_SERVICE_NAME=\"vestyy-backend\"") &&
      strcontains(base64decode(aws_launch_template.this.user_data), "OTEL_METRICS_EXPORTER=\"otlp\"") &&
      strcontains(base64decode(aws_launch_template.this.user_data), "OTEL_LOGS_EXPORTER=\"otlp\"") &&
      strcontains(local.alloy_bootstrap, "export VESTYY_OTLP_ENABLED=true") &&
      strcontains(local.alloy_config, "source_labels = [\"__otlp_enabled\"]") &&
      !strcontains(local.env_exports, "Authorization") &&
      length(base64decode(aws_launch_template.this.user_data)) < 16384
    )
    error_message = "Export all Java telemetry through the private host alias, preserve upstream sampling and keep credentials out of the container and user-data."
  }

  assert {
    condition = (
      strcontains(local.otel_config, "metrics = [otelcol.processor.resourcedetection.backend.input]") &&
      strcontains(local.otel_config, "logs    = [otelcol.processor.resourcedetection.backend.input]") &&
      strcontains(local.otel_config, "metrics = [otelcol.exporter.otlphttp.backend.input]") &&
      strcontains(local.otel_config, "logs    = [otelcol.exporter.otlphttp.backend.input]") &&
      !strcontains(local.otel_config, "loki.source.file \"backend\"") &&
      strcontains(local.alloy_config, "loki.source.journal \"default\"")
    )
    error_message = "Forward all three OTLP signals and retain bootstrap logs without duplicating OTLP application logs through file tailing."
  }
}

run "reject_insecure_otlp" {
  command = plan

  variables {
    grafana_cloud = {
      metrics_url = "https://metrics.example.com/api/prom/push"
      metrics_id  = "12345"
      logs_url    = "https://logs.example.com/loki/api/v1/push"
      logs_id     = "67890"
      token_arn   = "arn:aws:secretsmanager:ca-central-1:123456789012:secret:PROD/GRAFANA_ALLOY_TOKEN-abcdef"
      environment = "prod"
      fleet_url   = "https://fleet.example.com"
      fleet_id    = "13579"
      otlp = {
        endpoint    = "http://otlp.example.com/otlp"
        instance_id = "not-a-tenant"
      }
    }
  }

  expect_failures = [var.grafana_cloud]
}
