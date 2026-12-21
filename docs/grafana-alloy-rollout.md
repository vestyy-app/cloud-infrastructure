# Production Alloy rollout review — 2026-12-21

Status: implemented and checked locally; **not applied**. No token values were
read into Terraform, committed or used in local checks.

## Credential decision

Alloy reads the existing `PROD/GRAFANA_ALLOY_TOKEN` secret at runtime. The separate
`PROD/GRAFANA_ACCESS_POLICY_TOKEN` is not consumed. Replace the exposed Alloy token
in Grafana and Secrets Manager before deployment; the other token was not shared
as part of this setup. A token name alone does not prove scopes: ensure the saved
Alloy token retains the generated telemetry-write scopes.

## Expected Alloy changes

- Create `aws_iam_role_policy.grafana_alloy`, granting the EC2 role read access to
  the exact Alloy secret ARN, plus scoped KMS decryption if required.
- Update `module.backend.aws_launch_template.this` with the pinned Alloy 1.23.0
  setup, the supplied Linux integration metrics/journal pipeline, backend/bootstrap
  logs and host/EC2 labels. The Alloy user needs `adm` and `systemd-journal` access.
- Update `module.backend.aws_autoscaling_group.this` to the new launch-template
  version, triggering its existing rolling refresh.

The original plan's decoded launch-template user-data was **10,507 bytes**, before
the supplied Linux integration pipeline was added. Check the rendered size again
in the final production plan against EC2's 16 KiB limit. No new ingress rules or
Fleet remote configuration are added. CloudWatch forwarding remains enabled.
The updated bootstrap reconstructed with the original production plan inputs is
**13,688 bytes** and passes Bash syntax and Alloy configuration validation.

## Original workstation plan snapshot

This plan was generated on the original workstation branch, before the Alloy
commit was moved onto the latest remote `dev`. That newer base already carries
the production-aligned Lambda tags and `AdminDeleteUser` permission listed below.
The original saved plan is obsolete and must not be used for deployment. The
final `dev` commit needs its own fresh production plan before promotion/apply.

Command reviewed:

```bash
terraform -chdir=envs/prod plan -input=false -lock=false \
  -var-file=../../release.tfvars -out=/tmp/vestyy-alloy-validation/prod.tfplan
```

Result at that original checkout: **1 to add, 7 to change, 0 to destroy**. In
addition to Alloy, its older release file and role policy proposed:

| Resource | Existing production value | Planned value |
| --- | --- | --- |
| Email Lambda image | `vestyy/email-function:2.3.0` | `vestyy/email-function:2.1.0` |
| Listing processor image | `vestyy/listing-processor-function:2.1.0` | `vestyy/listing-processor-function:2.0.0` |
| EC2 role Cognito statement | Includes `cognito-idp:AdminDeleteUser` | Removes that action |

Each Lambda image change also updated its `live` alias. These differences existed
outside the Alloy change and are preserved correctly by basing this commit on
the latest `dev`. **Do not apply this original saved plan.** Regenerate and review
the complete plan from the final deployment commit, then obtain explicit
production approval under `AGENTS.md`. A saved local plan is not a standing approval.

## Verification performed

- Terraform formatting, validation and diff whitespace checks passed.
- Backend module plan tests: 6 passed, covering enabled/disabled collection,
  HTTPS validation and the existing networking/logging behavior.
- Production mock plan tests: 7 passed, including exact secret access, scoped
  KMS decryption and existing edge configuration.
- Local bootstrap tests: 4 passed, including shell syntax, plaintext/JSON secret
  handling, no secret output and preservation of prior credentials on failure.
- Official Alloy 1.23.0 Linux binary checksum matched its release manifest;
  `alloy validate` accepted the rendered configuration using a fake local token.
- Real production plan succeeded using existing AWS credentials. It checked the
  Alloy secret's existence/metadata, not its token value or actual write scopes.

Not verified: Amazon Linux package installation, runtime IAM/ACL behavior, actual
Grafana ingestion or ASG replacement behavior. After an approved deployment,
check the setup/Alloy services, metrics/logs in Explore, distinct instance labels
and continued CloudWatch logs. Install the Linux integration dashboards in the
Grafana UI separately.
