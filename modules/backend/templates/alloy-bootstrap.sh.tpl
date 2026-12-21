# Run telemetry setup independently: installation/secret failures retry without
# stopping backend bootstrap. Do not enable shell tracing in any of these scripts.
install -d -m 700 /etc/vestyy-alloy
cat > /etc/vestyy-alloy/config.alloy <<'ALLOY_CONFIG'
${config}
ALLOY_CONFIG

cat > /usr/local/sbin/vestyy-alloy-token <<'ALLOY_TOKEN'
#!/bin/bash
set -euo pipefail
umask 077
token_file=$(mktemp /etc/alloy/.grafana-token.XXXXXX)
trap 'rm -f "$token_file"' EXIT
AWS_PAGER="" AWS_RETRY_MODE=standard AWS_MAX_ATTEMPTS=5 \
  aws secretsmanager get-secret-value --region ${jsonencode(region)} \
  --secret-id ${jsonencode(token_arn)} --query SecretString --output text > "$token_file"
# Accept a plaintext token or Secrets Manager's key/value representation.
# Never print a secret, including in a validation error.
python3 - "$token_file" <<'PYTHON'
import json
import pathlib
import sys

path = pathlib.Path(sys.argv[1])
token = path.read_text().strip()
if token.startswith("{"):
    value = json.loads(token)
    token = value.get("GRAFANA_ALLOY_TOKEN", value.get("token", ""))
if not isinstance(token, str) or not token.startswith("glc_") or any(c.isspace() for c in token):
    raise SystemExit("Grafana secret must contain a Cloud access token")
path.write_text(token)
PYTHON
chown root:alloy "$token_file"
chmod 640 "$token_file"
mv -f "$token_file" /etc/alloy/grafana-token
ALLOY_TOKEN
chmod 700 /usr/local/sbin/vestyy-alloy-token

cat > /usr/local/sbin/vestyy-alloy-setup <<'ALLOY_SETUP'
#!/bin/bash
set -euo pipefail
cat > /etc/yum.repos.d/grafana.repo <<'GRAFANA_REPO'
[grafana]
name=grafana
baseurl=https://rpm.grafana.com
repo_gpgcheck=1
enabled=1
gpgcheck=1
gpgkey=https://rpm.grafana.com/gpg.key
sslverify=1
GRAFANA_REPO
dnf install -y alloy-${version} acl python3
systemctl stop alloy
install -o root -g alloy -m 640 /etc/vestyy-alloy/config.alloy /etc/alloy/config.alloy

# Use the stable EC2 ID rather than an IP address to distinguish replacements.
metadata_token=$(curl -fsS --connect-timeout 3 --max-time 10 -X PUT \
  -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' http://169.254.169.254/latest/api/token)
instance_id=$(curl -fsS --connect-timeout 3 --max-time 10 \
  -H "X-aws-ec2-metadata-token: $metadata_token" http://169.254.169.254/latest/meta-data/instance-id)
[[ "$instance_id" =~ ^i-[0-9a-f]+$ ]]
printf 'ALLOY_INSTANCE_ID=%s\n' "$instance_id" > /etc/alloy/instance.env

# Allow the packaged Alloy user to read the host system journal.
usermod -a -G adm,systemd-journal alloy

# Grant read access to existing logs and future rotated application logs.
setfacl -m u:alloy:rx,d:u:alloy:rx /var/log/backend
find /var/log/backend -maxdepth 1 -type f -exec setfacl -m u:alloy:r {} +
setfacl -m u:alloy:r /var/log/cloud-init-output.log

install -d /etc/systemd/system/alloy.service.d
cat > /etc/systemd/system/alloy.service.d/vestyy.conf <<'ALLOY_OVERRIDE'
[Service]
EnvironmentFile=/etc/alloy/instance.env
ExecStartPre=+/usr/local/sbin/vestyy-alloy-token
ALLOY_OVERRIDE
/usr/local/sbin/vestyy-alloy-token
ALLOY_INSTANCE_ID="$instance_id" /usr/bin/alloy validate /etc/alloy/config.alloy
systemctl daemon-reload
systemctl enable --now alloy
ALLOY_SETUP
chmod 700 /usr/local/sbin/vestyy-alloy-setup

cat > /etc/systemd/system/vestyy-alloy-setup.service <<'ALLOY_SERVICE'
[Unit]
Description=Install and configure Vestyy Alloy telemetry
Wants=network-online.target
After=network-online.target
StartLimitIntervalSec=0

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/vestyy-alloy-setup
RemainAfterExit=yes
Restart=on-failure
RestartSec=60s
TimeoutStartSec=10min
StandardOutput=append:/var/log/cloud-init-output.log
StandardError=inherit

[Install]
WantedBy=multi-user.target
ALLOY_SERVICE
systemctl daemon-reload
systemctl enable --now --no-block vestyy-alloy-setup
