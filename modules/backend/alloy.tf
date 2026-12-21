locals {
  alloy_config = var.grafana_cloud == null ? "" : file("${path.module}/templates/config.alloy.tpl")
  alloy_bootstrap = var.grafana_cloud == null ? "" : templatefile("${path.module}/templates/alloy-bootstrap.sh.tpl", {
    config  = local.alloy_config
    grafana = var.grafana_cloud
    region  = data.aws_region.current.region
  })
}
