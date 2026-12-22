# Production Alloy rollout — official binary flow

The current configuration replaces the custom Alloy systemd/RPM bootstrap with
the user-supplied Grafana Cloud Linux binary installer and run commands. See the
README's Grafana Cloud Alloy section for the exact public connection values.

- Runtime credential: plaintext `PROD/GRAFANA_ALLOY_TOKEN` from Secrets Manager.
- Separate `PROD/GRAFANA_ACCESS_POLICY_TOKEN`: not consumed.
- Fleet Management enabled with tenant `1970835`, 60s polling and `{}` attributes.
- Run installer with `RUN_ALLOY=0`, append the supplied Linux Server snippet,
  then start `./alloy-linux-amd64 run ./config.alloy` with the supplied token and
  collector-ID environment variables. Only detachment/log redirection is added.
- Remove custom Alloy service units, setup/token scripts, RPM repository setup,
  local token files and service-user/ACL setup.
- Keep Docker/backend configuration. Add the backend app file source to Alloy
  and label journal logs `log_type="system"`, app logs `log_type="application"`
  with `service="backend"`. Preserve multiline stack traces and app timestamps.
- Bootstrap file logs also go to Alloy with `log_type="bootstrap"`. Start Alloy
  before app secret retrieval/container startup. With Alloy enabled, no
  CloudWatch agent is installed or started. Preserve historical CloudWatch logs;
  no log-group deletion or retention change.

The EC2 secret-read policy remains necessary. Terraform never reads the token
value. The token must have the generated `set:alloy-data-write` permissions for
Fleet registration/configuration and telemetry writes.

## Live remediation verified on 2026-12-21

On `i-08b56b00c6c0fb17c`, launch-template version 17 contained the first custom
setup, whose service was failing before the Alloy RPM was installed. At the
user's explicit request, the Alloy-specific services, helper scripts, repository
configuration and local credential files were removed. The supplied official
binary installer was then run using `PROD/GRAFANA_ALLOY_TOKEN`, followed by the
supplied Linux snippet and binary run command. The backend and original
CloudWatch services were not modified.

The host already provides curl through `curl-minimal`; attempting to install the
full `curl` package conflicts on Amazon Linux 2023. Bootstrap now uses the
existing executable and installs only `unzip` if missing.

Live checks confirmed the binary process, successful local readiness, a
successfully loaded Fleet remote configuration and zero Alloy error log lines.
At the first delivery check, host metrics reported 380 samples sent and journal
logs reported 2,371 entries sent with HTTP 204 responses and zero dropped
entries. These are sender-side delivery checks, not a browser dashboard review.

The source also passed backend module tests (6), production mock tests (7), local
Python tests (9), both environment validations, formatting and Alloy validation
of the official generated base plus the exact supplied integration snippet.

The live remediation changes the current host, not the ASG launch template.
Future ASG instances need the corrected launch template to be deployed. Follow
`AGENTS.md`: review a fresh production plan and obtain explicit approval before
Terraform apply. Old saved plans are obsolete. The detached binary has no
service supervisor and does not automatically restart on failure or reboot.

Verification should cover Terraform formatting/validation and mock tests, the
local fake-token installer/run test, and Alloy validation of the official base
config plus the supplied snippet. Live verification must separately check the
binary process, local readiness, Fleet registration, metrics and journal logs.

## Separating logs in Grafana

Use the Loki data source in Explore:

```logql
{log_type="application", service="backend"}
```

```logql
{log_type="system"}
```

```logql
{log_type="bootstrap"}
```

Add an `instance` hostname filter to any query. New labels apply to newly
collected streams; existing Grafana log history is not relabeled. Stop live CloudWatch forwarding only after confirming Alloy reads both the
application and bootstrap files and Loki accepts writes.

## All ASG logs moved to Grafana — 2026-12-21

On the current instance `i-00213739b3ac63b8d`, Alloy was reloaded with application,
system and bootstrap labels. Before disabling CloudWatch, sender-side checks
confirmed 167 application lines and 245 bootstrap lines read, successful HTTP 204
Loki responses and healthy Alloy components. The CloudWatch agent was then
stopped and disabled; the backend container remained running. Existing CloudWatch
history was preserved. This live configuration update does not change the ASG
launch template; the source update must complete its normal production rollout.

## Delayed application file discovery fix

After the next ASG replacement, the application source did not open `app.log`:
Alloy started before the backend created that file, while bootstrap/system logs
continued reaching Loki. Both file sources now enable built-in `file_match`
with a 10-second rescan, so late-created files are found without a config reload.

The regression was reproduced with the original configuration: a local Alloy
process and fake Loki endpoint failed to deliver a file created after readiness.
With discovery enabled, that same real-binary test passed. Set `ALLOY_BINARY` to
run `scripts/tests/test_alloy_file_discovery.py`; no production credentials or
Grafana endpoints are used. The live instance was reloaded with this fix.

## Host metadata labels

Host metrics include `env="prod"`, the OS pretty name as `os_name`, EC2
`instance_id` and the launch timestamp as `launch_date`. IMDSv2 supplies the
identity document's `pendingTime`; no EC2 Describe API permission is added.
`asserts_env` and `asserts_site` identify the environment/region for knowledge
graph mapping. App, bootstrap and journal streams also receive the `env` label.
These labels are available for queries/tables; adding arbitrary columns to
Grafana's built-in Host Monitoring UI is a separate dashboard configuration.
