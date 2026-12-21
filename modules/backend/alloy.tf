locals {
  alloy_config = var.grafana_cloud == null ? "" : templatefile("${path.module}/templates/config.alloy.tpl", {
    grafana  = var.grafana_cloud
    region   = data.aws_region.current.region
    asg_name = "${var.name_prefix}-asg"
    service  = var.name_prefix
  })
  alloy_bootstrap = var.grafana_cloud == null ? "" : templatefile("${path.module}/templates/alloy-bootstrap.sh.tpl", {
    config    = local.alloy_config
    token_arn = var.grafana_cloud.token_arn
    region    = data.aws_region.current.region
    version   = var.alloy_version
  })
}
