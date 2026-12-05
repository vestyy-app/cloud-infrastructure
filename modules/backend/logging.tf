resource "aws_cloudwatch_log_group" "backend" {
  name              = "/aws/ec2/${var.name_prefix}"
  retention_in_days = 7
}

locals {
  cloudwatch_agent_config = jsonencode({
    agent = { region = data.aws_region.current.region }
    logs = {
      logs_collected = {
        files = {
          collect_list = [
            {
              file_path                = "/var/log/backend/app.log"
              log_group_name           = aws_cloudwatch_log_group.backend.name
              log_stream_name          = "{instance_id}/app"
              multi_line_start_pattern = "^[0-9]{4}-[0-9]{2}-[0-9]{2}"
            },
            {
              file_path       = "/var/log/cloud-init-output.log"
              log_group_name  = aws_cloudwatch_log_group.backend.name
              log_stream_name = "{instance_id}/cloud-init"
            },
          ]
        }
      }
    }
  })
}
