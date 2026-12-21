// Application telemetry from the Java agent. The installer supplies the token
// in Alloy's environment; no Grafana credentials enter the backend container.
otelcol.receiver.otlp "backend" {
  http {
    endpoint = sys.env("ALLOY_OTLP_LISTEN_ADDRESS")
  }
  output {
    traces  = [otelcol.processor.resourcedetection.backend.input]
    metrics = [otelcol.processor.resourcedetection.backend.input]
    logs    = [otelcol.processor.resourcedetection.backend.input]
  }
}

// Match the Linux Server integration's host identity detector order.
otelcol.processor.resourcedetection "backend" {
  detectors = ["env", "ec2", "azure", "gcp", "system"]
  timeout   = "10s"
  override  = false
  system {
    resource_attributes {
      host.id {
        enabled = true
      }
    }
  }
  output {
    traces  = [otelcol.processor.batch.backend.input]
    metrics = [otelcol.processor.batch.backend.input]
    logs    = [otelcol.processor.batch.backend.input]
  }
}

otelcol.processor.batch "backend" {
  timeout             = "1s"
  send_batch_size     = 512
  send_batch_max_size = 1024
  output {
    traces  = [otelcol.exporter.otlphttp.backend.input]
    metrics = [otelcol.exporter.otlphttp.backend.input]
    logs    = [otelcol.exporter.otlphttp.backend.input]
  }
}

otelcol.auth.basic "backend" {
  // Compatible with the tested Alloy 1.23.0 basic-auth extension.
  username = ${jsonencode(otlp.instance_id)}
  password = sys.env("GCLOUD_RW_API_KEY")
}

otelcol.exporter.otlphttp "backend" {
  client {
    endpoint = ${jsonencode(otlp.endpoint)}
    auth     = otelcol.auth.basic.backend.handler
  }
  sending_queue {
    enabled    = true
    queue_size = 256
  }
  retry_on_failure {
    enabled          = true
    initial_interval = "1s"
    max_interval     = "30s"
    max_elapsed_time = "5m"
  }
}
