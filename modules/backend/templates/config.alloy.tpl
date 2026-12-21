// Terraform owns this configuration. Fleet remote configuration is disabled.
local.file "grafana_token" {
  filename  = "/etc/alloy/grafana-token"
  is_secret = true
}

discovery.relabel "integrations_node_exporter" {targets = prometheus.exporter.unix.integrations_node_exporter.targets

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
  scrape_interval = "60s"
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

prometheus.remote_write "metrics_service" {
  external_labels = {
    ec2_instance_id = sys.env("ALLOY_INSTANCE_ID"),
    environment = ${jsonencode(grafana.environment)},
    service     = ${jsonencode(service)},
    region      = ${jsonencode(region)},
    asg         = ${jsonencode(asg_name)},
  }
  endpoint {
    url = ${jsonencode(grafana.metrics_url)}
    basic_auth {
      username = ${jsonencode(grafana.metrics_id)}
      password = local.file.grafana_token.content
    }
  }
}

loki.source.file "backend" {
  targets = [{
    __path__ = "/var/log/backend/app.log",
    job      = "backend",
    instance = sys.env("ALLOY_INSTANCE_ID"),
  }]
  forward_to = [loki.process.backend.receiver]
}

loki.process "backend" {
  stage.multiline {
    firstline     = "^[0-9]{4}-[0-9]{2}-[0-9]{2}"
    max_wait_time = "3s"
    max_lines     = 256
  }
  forward_to = [loki.write.grafana_cloud_loki.receiver]
}

loki.source.file "bootstrap" {
  targets = [{
    __path__ = "/var/log/cloud-init-output.log",
    job      = "cloud-init",
    instance = sys.env("ALLOY_INSTANCE_ID"),
  }]
  forward_to = [loki.write.grafana_cloud_loki.receiver]
}

loki.write "grafana_cloud_loki" {
  external_labels = {
    ec2_instance_id = sys.env("ALLOY_INSTANCE_ID"),
    environment = ${jsonencode(grafana.environment)},
    service     = ${jsonencode(service)},
    region      = ${jsonencode(region)},
    asg         = ${jsonencode(asg_name)},
  }
  endpoint {
    url = ${jsonencode(grafana.logs_url)}
    basic_auth {
      username = ${jsonencode(grafana.logs_id)}
      password = local.file.grafana_token.content
    }
  }
}
