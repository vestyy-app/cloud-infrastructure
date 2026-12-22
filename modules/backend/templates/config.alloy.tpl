discovery.relabel "integrations_node_exporter" {
  targets = prometheus.exporter.unix.integrations_node_exporter.targets

  rule {
    target_label = "env"
    replacement  = sys.env("VESTYY_ENV")
  }
  rule {
    target_label = "asserts_env"
    replacement  = sys.env("VESTYY_ENV")
  }
  rule {
    target_label = "asserts_site"
    replacement  = sys.env("VESTYY_REGION")
  }
  rule {
    target_label = "os_name"
    replacement  = sys.env("VESTYY_OS_NAME")
  }
  rule {
    target_label = "instance_id"
    replacement  = sys.env("VESTYY_INSTANCE_ID")
  }
  rule {
    target_label = "launch_date"
    replacement  = sys.env("VESTYY_LAUNCH_DATE")
  }

  rule {
    target_label = "instance"
    replacement  = constants.hostname
  }

  rule {
    target_label = "job"
    replacement = "integrations/node_exporter"
  }
}

prometheus.exporter.unix "integrations_node_exporter" {
  disable_collectors = ["ipvs", "btrfs", "infiniband", "xfs", "zfs"]

  filesystem {
    fs_types_exclude     = "^(autofs|binfmt_misc|bpf|cgroup2?|configfs|debugfs|devpts|devtmpfs|tmpfs|fusectl|hugetlbfs|iso9660|mqueue|nsfs|overlay|proc|procfs|pstore|rpc_pipefs|securityfs|selinuxfs|squashfs|sysfs|tracefs)$"
    mount_points_exclude = "^/(dev|proc|run/credentials/.+|sys|var/lib/docker/.+)($|/)"
    mount_timeout        = "5s"
  }

  netclass {
    ignored_devices = "^(veth.*|cali.*|[a-f0-9]{15})$"
  }

  netdev {
    device_exclude = "^(veth.*|cali.*|[a-f0-9]{15})$"
  }
}

prometheus.scrape "integrations_node_exporter" {
  targets    = discovery.relabel.integrations_node_exporter.output
  forward_to = [prometheus.relabel.integrations_node_exporter.receiver]
}

prometheus.relabel "integrations_node_exporter" {
  forward_to = [otelcol.receiver.prometheus.integrations_node_exporter.receiver]

  rule {
    source_labels = ["__name__"]
    regex         = "node_scrape_collector_.+"
    action        = "drop"
  }
}

otelcol.receiver.prometheus "integrations_node_exporter" {
  output {
    metrics = [otelcol.processor.resourcedetection.integrations_node_exporter.input]
  }
}

// Detectors run in order, first match wins. This order must match how host.id is
// resolved for this host's application telemetry.
otelcol.processor.resourcedetection "integrations_node_exporter" {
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
    metrics = [otelcol.processor.transform.integrations_node_exporter.input]
  }
}

otelcol.processor.transform "integrations_node_exporter" {
  error_mode = "ignore"

  metric_statements {
    context    = "datapoint"
    statements = [
      `set(datapoint.attributes["host_id"], resource.attributes["host.id"]) where resource.attributes["host.id"] != nil`,
    ]
  }

  output {
    metrics = [otelcol.exporter.prometheus.integrations_node_exporter.input]
  }
}

otelcol.exporter.prometheus "integrations_node_exporter" {
  forward_to = [prometheus.remote_write.metrics_service.receiver]

  add_metric_suffixes  = true
  include_target_info  = false
  include_scope_info   = false
  include_scope_labels = false
}

loki.relabel "integrations_node_exporter" {
  forward_to = [loki.write.grafana_cloud_loki.receiver]
  rule {
    target_label = "env"
    replacement  = sys.env("VESTYY_ENV")
  }
  rule {
    target_label = "log_type"
    replacement  = "system"
  }
  rule {
    target_label = "job"
    replacement  = "integrations/node_exporter"
  }
  rule {
    target_label = "instance"
    replacement  = constants.hostname
  }
}

journal_module "integrations_node_exporter" {
  forward_to = [loki.relabel.integrations_node_exporter.receiver]
}

//JOURNAL
declare "journal_module" {
  argument "forward_to" {
      optional = false
  }

  loki.source.journal "default"  {
      max_age       = "12h0m0s"
      forward_to    = [loki.process.default.receiver]
      relabel_rules = loki.relabel.default.rules
  }

  loki.relabel "default" {
      rule {
          source_labels = ["__journal__systemd_unit"]
          target_label  = "unit"
      }
      rule {
          source_labels = ["__journal__boot_id"]
          target_label  = "boot_id"
      }
      rule {
          source_labels = ["__journal__transport"]
          target_label  = "transport"
      }
      rule {
          source_labels = ["__journal_priority_keyword"]
          target_label  = "level"
      }
      forward_to    = []
  }
  loki.process "default" {
      forward_to    = argument.forward_to.value
  }
}

discovery.relabel "backend_logs" {
  targets = [{
    __path__ = "/var/log/backend/app.log",
    job      = "vestyy/backend",
    service  = "backend",
    log_type = "application",
    env      = sys.env("VESTYY_ENV"),
    instance = constants.hostname,
    __otlp_enabled = sys.env("VESTYY_OTLP_ENABLED"),
  }]
  // Drop application file targets when the Java agent exports OTLP logs.
  rule {
    source_labels = ["__otlp_enabled"]
    regex         = "true"
    action        = "drop"
  }
  rule {
    regex  = "__otlp_enabled"
    action = "labeldrop"
  }
}

loki.source.file "backend" {
  file_match {
    enabled     = true
    sync_period = "10s"
  }
  targets = discovery.relabel.backend_logs.output
  forward_to = [loki.process.backend.receiver]
}

loki.process "backend" {
  stage.multiline {
    firstline     = "^[0-9]{4}-[0-9]{2}-[0-9]{2}"
    max_wait_time = "3s"
    max_lines     = 256
  }
  stage.regex {
    expression = "^(?P<timestamp>\\S+)"
  }
  stage.timestamp {
    source            = "timestamp"
    format            = "RFC3339Nano"
    action_on_failure = "skip"
  }
  forward_to = [loki.write.grafana_cloud_loki.receiver]
}

loki.source.file "bootstrap" {
  file_match {
    enabled     = true
    sync_period = "10s"
  }
  targets = [{
    __path__ = "/var/log/cloud-init-output.log",
    job      = "vestyy/bootstrap",
    service  = "backend",
    log_type = "bootstrap",
    env      = sys.env("VESTYY_ENV"),
    instance = constants.hostname,
  }]
  forward_to = [loki.write.grafana_cloud_loki.receiver]
}
