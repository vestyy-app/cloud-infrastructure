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

run "forward_application_and_bootstrap_logs" {
  command = plan

  assert {
    condition = (
      aws_cloudwatch_log_group.backend.name == "/aws/ec2/backend" &&
      aws_cloudwatch_log_group.backend.retention_in_days == 7 &&
      jsondecode(local.cloudwatch_agent_config).agent.region == "ca-central-1" &&
      toset([for log in jsondecode(local.cloudwatch_agent_config).logs.logs_collected.files.collect_list : log.file_path]) == toset([
        "/var/log/backend/app.log", "/var/log/cloud-init-output.log",
      ]) &&
      alltrue([for log in jsondecode(local.cloudwatch_agent_config).logs.logs_collected.files.collect_list :
        log.log_group_name == aws_cloudwatch_log_group.backend.name && startswith(log.log_stream_name, "{instance_id}/")
      ])
    )
    error_message = "Application and bootstrap logs must reach the managed log group with per-instance streams and seven-day retention."
  }

  assert {
    condition = (
      strcontains(base64decode(aws_launch_template.this.user_data), local.cloudwatch_agent_config) &&
      strcontains(base64decode(aws_launch_template.this.user_data), "systemctl enable amazon-cloudwatch-agent") &&
      strcontains(base64decode(aws_launch_template.this.user_data), "-a fetch-config -m ec2 -s") &&
      strcontains(base64decode(aws_launch_template.this.user_data), "-e LOGGING_FILE_NAME=/logs/app.log")
    )
    error_message = "Instance bootstrap must install the rendered configuration, start the agent and keep the application log mount configured."
  }
}
