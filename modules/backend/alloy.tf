locals {
  otlp_enabled = var.grafana_cloud == null ? false : var.grafana_cloud.otlp != null
  otel_environment = local.otlp_enabled ? {
    OTEL_SDK_DISABLED           = "false"
    OTEL_SERVICE_NAME           = "vestyy-backend"
    OTEL_EXPORTER_OTLP_ENDPOINT = "http://host.docker.internal:4318"
    OTEL_EXPORTER_OTLP_PROTOCOL = "http/protobuf"
    OTEL_TRACES_EXPORTER        = "otlp"
    OTEL_METRICS_EXPORTER       = "otlp"
    OTEL_LOGS_EXPORTER          = "otlp"
    OTEL_TRACES_SAMPLER         = "parentbased_always_on"
    OTEL_PROPAGATORS            = "tracecontext,baggage"
    OTEL_RESOURCE_ATTRIBUTES    = "service.namespace=vestyy,deployment.environment.name=${var.grafana_cloud.environment},cloud.region=${data.aws_region.current.region},service.version=${var.image_tag}"
  } : {}
  alloy_config = var.grafana_cloud == null ? "" : file("${path.module}/templates/config.alloy.tpl")
  otel_config = local.otlp_enabled ? templatefile("${path.module}/templates/backend-otel.alloy.tpl", {
    otlp = var.grafana_cloud.otlp
  }) : ""
  alloy_bootstrap = var.grafana_cloud == null ? "" : templatefile("${path.module}/templates/alloy-bootstrap.sh.tpl", {
    config       = local.alloy_config
    otel_config  = local.otel_config
    otlp_enabled = local.otlp_enabled
    grafana      = var.grafana_cloud
    region       = data.aws_region.current.region
  })
}
