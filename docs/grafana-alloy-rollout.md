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
  local token files, service-user/ACL setup and custom file/label pipelines.
- Keep the original Docker/backend and CloudWatch configuration.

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
