// Terraform owns this configuration. Fleet remote configuration is disabled.
local.file "grafana_token" {
  filename  = "/etc/alloy/grafana-token"
  is_secret = true
}

prometheus.exporter.unix "host" {
  disable_collectors = ["ipvs", "btrfs", "infiniband", "zfs"]
  filesystem {
    mount_points_exclude = "^/(dev|proc|sys|var/lib/docker/.+)($|/)"
    fs_types_exclude     = "^(autofs|binfmt_misc|bpf|cgroup2?|configfs|debugfs|devpts|devtmpfs|fusectl|hugetlbfs|mqueue|nsfs|overlay|proc|procfs|pstore|rpc_pipefs|securityfs|selinuxfs|squashfs|sysfs|tracefs|tmpfs)$"
  }
  netdev {
    device_exclude = "^(veth.*|docker.*|br-.*)$"
  }
}

discovery.relabel "host" {
  targets = prometheus.exporter.unix.host.targets
  rule {
    target_label = "instance"
    replacement  = sys.env("ALLOY_INSTANCE_ID")
  }
  rule {
    target_label = "job"
    replacement  = "integrations/node_exporter"
  }
  rule {
    target_label = "host_id"
    replacement  = sys.env("ALLOY_INSTANCE_ID")
  }
}

prometheus.scrape "host" {
  targets         = discovery.relabel.host.output
  scrape_interval = "60s"
  forward_to      = [prometheus.remote_write.cloud.receiver]
}

prometheus.remote_write "cloud" {
  external_labels = {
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
  forward_to = [loki.write.cloud.receiver]
}

loki.source.file "bootstrap" {
  targets = [{
    __path__ = "/var/log/cloud-init-output.log",
    job      = "cloud-init",
    instance = sys.env("ALLOY_INSTANCE_ID"),
  }]
  forward_to = [loki.write.cloud.receiver]
}

loki.write "cloud" {
  external_labels = {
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
