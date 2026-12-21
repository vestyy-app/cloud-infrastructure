# Grafana's supplied Linux binary installation and run flow. No custom service.
# Keep the token out of user-data and logs; never enable shell tracing.
umask 077
command -v curl >/dev/null
command -v unzip >/dev/null || yum install -y unzip
mkdir -p /opt/grafana-alloy
cd /opt/grafana-alloy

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
GCLOUD_FM_COLLECTOR_ID=$(hostname -s) \
  nohup ./alloy-linux-amd64 run ./config.alloy > ./alloy.log 2>&1 < /dev/null &
unset GCLOUD_RW_API_KEY
