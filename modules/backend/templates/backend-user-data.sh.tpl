#!/bin/bash
set -euo pipefail

# System setup
yum update -y
yum install -y docker awscli
systemctl enable --now docker

# App log directory (mounted into the container at /logs)
mkdir -p /var/log/backend
chmod 777 /var/log/backend

%{ if !grafana_enabled ~}
yum install -y amazon-cloudwatch-agent

# Start log forwarding before secret retrieval and container startup so bootstrap
# failures are visible too. The quoted heredoc preserves the generated JSON.
cat > /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json <<'CLOUDWATCH_CONFIG'
${cloudwatch_agent_config}
CLOUDWATCH_CONFIG
systemctl enable amazon-cloudwatch-agent
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config -m ec2 -s \
  -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json

%{ endif ~}

${alloy_bootstrap}

# Fetch the allowlisted secrets from Secrets Manager using the instance profile.
# Only secret names and their target environment-variable names are baked into
# the launch template; values are written to a root-only env file so they never
# appear in user-data, cloud-init logs or the docker command line. Do not add
# `set -x` to this script.
ENV_FILE=/etc/backend.env
install -m 600 /dev/null "$ENV_FILE"

%{ for env_name, secret_name in secret_names ~}
  secret_value="$(aws secretsmanager get-secret-value \
    --region "${aws_region}" \
    --secret-id ${jsonencode(secret_name)} \
    --query SecretString \
    --output text)"

  printf '${env_name}=%s\n' "$secret_value" >> "$ENV_FILE"
%{ endfor ~}

# Authenticate to ECR
aws ecr get-login-password --region ${aws_region} \
  | docker login --username AWS --password-stdin $(echo "${ecr_url}" | cut -d/ -f1)

# Pull and run the backend container
docker pull ${ecr_url}:${image_tag}
docker rm -f backend || true
docker run -d \
  --name backend \
  --restart always \
  -p ${host_port}:${app_port} \
  -v /var/log/backend:/logs \
  -e LOGGING_FILE_NAME=/logs/app.log \
  --env-file "$ENV_FILE" \
%{ if otlp_enabled ~}
  --add-host=host.docker.internal:host-gateway \
%{ endif ~}
  ${env_exports} \
  ${ecr_url}:${image_tag}
