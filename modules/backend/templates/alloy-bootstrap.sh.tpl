# Grafana's supplied Linux binary installation and run flow. No custom service.
# Keep the token out of user-data and logs; never enable shell tracing.
umask 077
command -v curl >/dev/null
command -v unzip >/dev/null || yum install -y unzip
mkdir -p /opt/grafana-alloy
cd /opt/grafana-alloy

# Host metadata is read from the machine and IMDSv2, without extra IAM grants.
metadata_token=$(curl -fsS --connect-timeout 3 --max-time 10 -X PUT \
  -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' http://169.254.169.254/latest/api/token)
identity_document=$(curl -fsS --connect-timeout 3 --max-time 10 \
  -H "X-aws-ec2-metadata-token: $metadata_token" \
  http://169.254.169.254/latest/dynamic/instance-identity/document)
VESTYY_ENV=${jsonencode(grafana.environment)}
VESTYY_OS_NAME=$(. /etc/os-release; printf '%s' "$PRETTY_NAME")
VESTYY_INSTANCE_ID=$(printf '%s' "$identity_document" | python3 -c 'import json,sys; print(json.load(sys.stdin)["instanceId"])')
VESTYY_LAUNCH_DATE=$(printf '%s' "$identity_document" | python3 -c 'import json,sys; print(json.load(sys.stdin)["pendingTime"])')
VESTYY_REGION=${jsonencode(region)}
export VESTYY_ENV VESTYY_OS_NAME VESTYY_INSTANCE_ID VESTYY_LAUNCH_DATE VESTYY_REGION

GCLOUD_RW_API_KEY="$(aws secretsmanager get-secret-value \
  --region ${jsonencode(region)} --secret-id ${jsonencode(grafana.token_arn)} \
  --query SecretString --output text)"
export GCLOUD_RW_API_KEY

# Generate the base config before appending the supplied Linux integration.
GCLOUD_HOSTED_METRICS_ID=${jsonencode(grafana.metrics_id)} \
GCLOUD_HOSTED_METRICS_URL=${jsonencode(grafana.metrics_url)} \
GCLOUD_HOSTED_LOGS_ID=${jsonencode(grafana.logs_id)} \
GCLOUD_HOSTED_LOGS_URL=${jsonencode(grafana.logs_url)} \
GCLOUD_FM_URL=${jsonencode(grafana.fleet_url)} \
GCLOUD_FM_POLL_FREQUENCY="60s" \
GCLOUD_FM_HOSTED_ID=${jsonencode(grafana.fleet_id)} \
GCLOUD_FM_LOCAL_ATTRIBUTES="{}" \
ARCH="amd64" RUN_ALLOY=0 \
  /bin/sh -c "$(curl -fsSL https://storage.googleapis.com/cloud-onboarding/alloy/scripts/install-linux-binary.sh)"

cat >> ./config.alloy <<'LINUX_INTEGRATION'

${config}
LINUX_INTEGRATION

%{ if otlp_enabled ~}
# Keep application OTLP on Docker's host-side bridge. The backend container uses
# Docker's host-gateway alias to reach this same private address.
ALLOY_OTLP_LISTEN_ADDRESS=$(docker network inspect bridge --format '{{(index .IPAM.Config 0).Gateway}}')
[[ "$ALLOY_OTLP_LISTEN_ADDRESS" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]
export ALLOY_OTLP_LISTEN_ADDRESS="$ALLOY_OTLP_LISTEN_ADDRESS:4318"
cat >> ./config.alloy <<'BACKEND_OTLP'

${otel_config}
BACKEND_OTLP
%{ endif ~}

# This is the supplied run command, detached so cloud-init can finish.
export VESTYY_OTLP_ENABLED=${jsonencode(otlp_enabled)}
GCLOUD_FM_COLLECTOR_ID=$(hostname -s) \
  nohup ./alloy-linux-amd64 run ./config.alloy > ./alloy.log 2>&1 < /dev/null &
unset GCLOUD_RW_API_KEY
