# aws-infra (Vestyy)

Terraform-managed AWS infrastructure for Vestyy, in **ca-central-1**.

## Repository layout

```
modules/
  storage/                 single S3 bucket + versioning, encryption, CORS, lifecycle, image access policy
  queue/                   SQS queue + DLQ (redrive, SSE, long polling)
  registry/                ECR repositories (scan-on-push, lifecycle policies)
  image_optimizer_lambda/  container-image Lambda + IAM + SQS event source mapping
  cognito/                 user pool + app client + per-value Secrets Manager entries (PROD_/DEV_ prefixed)
  realtime/                AppSync Events for private chat/notification channels, logs, and alarms
  public_parameters/       Standard SSM String parameters for shared infrastructure values
  app_config/              shared secret maps (created + external), public env, IAM read ARNs (backend)
  service_role/            EC2 service role + instance profile (S3, SQS, prefixed secret read, Cognito admin)
  backend/                 dedicated VPC, ALB, target group, launch template, ASG, user-data (fetches secrets at boot)
envs/
  dev/                     dev environment root (bucket + queue + dev Lambda + dev ECR + dev service role — NO ALB/ASG)
  prod/                    prod environment root (everything + prod service role + backend ALB/ASG)
release.tfvars             shared image tags promoted from dev to prod
.github/workflows/workflow.yml  validate/plan/apply pipeline
```

## Environments — how dev and prod differ

| | dev | prod |
|---|---|---|
| Bucket | `vestyy-dev-assets` | `vestyy-prod-assets` |
| EC2 service role | `dev-service-role` (instance profile) | `prod-service-role` (instance profile) |
| Cognito | `dev-auth-users` pool + client | `auth-users` pool + client |
| AppSync Events | `dev-realtime` | `prod-realtime` |
| Prefixes | `static/`, `listings/`, `users/` (placeholder folders created) | same |
| SQS | `dev-listing-processor` (+ DLQ) | `listing-processor` (+ DLQ) |
| Lambda | `dev-listing-processor-function` | `listing-processor-function` |
| ECR | `vestyy/backend`, `vestyy/listing-processor-function` | `vestyy/backend`, `vestyy/listing-processor-function` |
| ALB / ASG / EC2 | **none** | `backend-alb` + `backend-asg` (1–4 × t3.small) |
| Watermark | `VESTYY-DEV` | `VESTYY` |
| State key | `dev/terraform.tfstate` | `prod/terraform.tfstate` |

Branching model: **`dev` and `prod` branches, environment separation by directory.**
CI selects `envs/dev` for a push to `dev` and `envs/prod` for a push to `prod`.
Both plan jobs load the root `release.tfvars` from the checked-out commit.

Application release pipelines open PRs against `dev` updating their component's
image tag in `release.tfvars`. After testing dev, promote the `dev` commits to
`prod` through your normal merge/rebase PR. That promotion carries the exact same
backend, listing processor, and email tags; no separate prod version-bump PR or
GitHub version variable is needed. The file can differ between branches until
promotion, so a new dev release does not change prod early. Keep prod-specific
infrastructure settings in `envs/prod`, outside the shared release file.

Prod apply uses the saved prod plan and the existing GitHub `prod` environment
approval gate. Protect both branches and configure required reviewers for prod.

## Usage

Terraform manages **nothing for CI** — the pipeline receives an AWS admin user's
credentials from protected CI/CD variables (see below). Per environment:

```bash
cd envs/prod        # or envs/dev
terraform init
terraform fmt -check -recursive
terraform validate
terraform plan -var-file=../../release.tfvars
```

## Apply policy — plan and validate only

**Never run `terraform apply`** (or `terraform destroy`, `terraform import`, or
`terraform state` mutations) automatically. This applies to local runs,
scripts, AI agents, and any other automation.

The only allowed default flow is:

1. `terraform fmt -check -recursive`
2. `terraform init` / `terraform init -backend=false`
3. `terraform validate`
4. `terraform plan`

Run `terraform apply` **only** when the user explicitly asks for it and confirms
the environment, the plan, and the expected changes. If there is any doubt, stop
and ask first. The GitHub Actions pipeline's existing apply jobs are defined separately in
`.github/workflows/workflow.yml`; this policy covers manual and agent-run commands.

Released image tags are tracked once in the root `release.tfvars`. Both CI plan
jobs pass `-var-file=../../release.tfvars` using `TF_CLI_ARGS_plan`; this explicit
file takes precedence over local tfvars and `TF_VAR_*` image tags. Apply consumes
the saved plan, so it uses exactly the versions reviewed during planning.
For local plans, pass the same `-var-file` argument as shown above. Environment
resource naming defaults live in each environment's `variables.tf`.

When rolling out this migration, publish the shared `bump-infra-tag` action change
first, then merge the infra change into dev. The action defaults to `release.tfvars`
and supports callers still passing `envs/dev/terraform.tfvars`: it redirects to the
shared file when the old file is absent. This keeps older email/listing processor
release workflows working during migration. Then promote the infra commits to prod.

## State backend

Each env uses its own S3 state key (`dev/terraform.tfstate`, `prod/terraform.tfstate`)
in a shared bucket `vestio-terraform-state-cac1` with native S3 locking (`use_lockfile`,
Terraform ≥ 1.10). Keep this existing backend bucket and state keys during the
Vestyy rename; no state migration is required. Terraform initializes this backend
before it can create application resources. For a new AWS account only, create
the bucket once before the first init:

```bash
aws s3api create-bucket --bucket vestio-terraform-state-cac1 \
  --region ca-central-1 --create-bucket-configuration LocationConstraint=ca-central-1
aws s3api put-bucket-versioning --bucket vestio-terraform-state-cac1 \
  --versioning-configuration Status=Enabled
aws s3api put-public-access-block --bucket vestio-terraform-state-cac1 \
  --public-access-block-configuration \
  BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```

If you don't want remote state yet, comment out `backend.tf` and use local state
(don't commit it — it's gitignored).

### Application resource naming changes

The project tag and public brand are `vestyy`. Most AWS resource names use the service
and environment, without a project prefix. Shared ECR repositories retain the
`vestyy/` namespace. Asset buckets use the shorter project-qualified names
`vestyy-dev-assets` and `vestyy-prod-assets`; S3 still requires global uniqueness.

CI continues using the existing state to plan and apply the new application
resource names. The Terraform state bucket retains its original name. The existing
asset buckets remain managed at `module.storage`, using `retained_bucket_name`
(`vestio-dev-assets` / `vestio-assets`). New buckets are created at
`module.active_storage`; CloudFront, backend configuration, IAM permissions and the
listing processor use these new buckets immediately. Bucket deletion is blocked
by `prevent_destroy` and `force_destroy = false`. Before deploying:

- Review the plan for replacements of Lambda functions, IAM roles, queues, and
  backend resources. Asset buckets should be retained or created, not replaced.
  Preserve queued work when switching queues.
- Publish the released backend image to `vestyy/backend` before deploying it.
  Terraform passes the new bucket, queue, and email alias values to its consumers.
- Keep `static.vestyy.com`, `dev.static.vestyy.com`, and `api.vestyy.com` as the public
  endpoints. Local backend defaults now use the renamed dev bucket and queue.

After CI provisions the new buckets, copy the existing files manually:

```bash
aws s3 sync s3://vestio-dev-assets s3://vestyy-dev-assets
# Run separately for production after deploying its configuration:
aws s3 sync s3://vestio-assets s3://vestyy-prod-assets
```

Services switch immediately, so existing images can be unavailable until the copy
finishes. Pause writes during the final copy and verify object counts and public
image URLs. These sync commands copy current objects, not historical versions;
the old versioned buckets remain available. Do not add `--delete` to the copy.
The `bucket_name` output identifies active storage; `retained_bucket_name`
identifies the original copy source. Dev also retains the previously created
`dev-assets-187692046882-ca-central-1` bucket at `module.assets_storage` and exposes
it as `previous_bucket_name`; copy any newer files from it as needed before
retiring it. No numbered bucket is provisioned in prod.

Changing these files does not migrate state, copy assets, or rename live resources.

## Secrets policy — no placeholders in Git

Do **not** commit placeholder secrets to be sed-replaced in CI. Instead:

- **Non-secret config** → baked into `envs/<env>/variables.tf` (env-specific defaults).
- **CI** → secrets are masked, protected CI/CD variables. Runtime secrets are
  not passed through Terraform at all: they live in Secrets Manager and the
  backend launch template reads them at boot via the instance profile.
- **Release versions** → tracked root `release.tfvars`, shared by both environments.
- **Local runs** → untracked environment `terraform.tfvars` (gitignored) or shell exports.
- If you already run **HashiCorp Vault**, prefer it for secret env vars over CI
  variables: authenticate the job to Vault (AppRole/JWT auth) and `vault read` the
  values in `before_script`, exporting them as `TF_VAR_*`.

## CI: an existing AWS admin user — nothing created in Terraform

The pipeline uses the credentials of an **already-existing AWS admin user**
(created and managed outside this repo — e.g. via console/IAM Identity Center).
Terraform manages **nothing** for CI; it only builds the dev/prod infrastructure.

GitLab **Settings → CI/CD → Variables** (both **masked + protected**; protected
refs = `dev` and `prod` branches only):

- `AWS_ACCESS_KEY_ID`
- `AWS_SECRET_ACCESS_KEY`

Job behaviour:

| Pipeline trigger | Jobs that get cloud credentials |
|---|---|
| MR / feature branch | none — `terraform:validate` only |
| push/merge to `dev` | dev plan (+ automatic apply) |
| push/merge to `prod` | prod plan (+ **manual** apply) |

**Protection model**: the variables are masked + protected and only the `dev` and
`prod` branches are protected, so the admin key never reaches MRs or feature
branches. Branch safety is enforced by pipeline rules and environment protection,
not IAM — keep `prod` apply manual and protect the `prod` branch/environment
(authorized appliers only). Rotate this key periodically in AWS and update the two
CI variables (prefer IAM Identity Center short-lived tokens if your plan supports
them — same variables, no storage of static keys at all).

`listing_processor_image_tag` is required in `release.tfvars`. Plan fails if it is missing or empty.

## Cognito (both environments)

Each env creates an **email-based** Cognito user pool (`dev-auth-users` /
`auth-users`) and an app client (`generate_secret = true`, SRP + password + refresh +
**admin-password** auth flows — the backend's `/api/auth/login` uses `ADMIN_NO_SRP_AUTH` —
access token 1h / ID token 24h / refresh 30d, min password length 12 with
all character classes, admin-only recovery, MFA off by default).

The backend calls Cognito itself: `signup` → `SignUp` (public API, no IAM permission
needed, SECRET_HASH derived from the client secret), `login` → `AdminInitiateAuth`
(ADMIN_NO_SRP_AUTH). For the latter, the prod instance role gets
`cognito-idp:AdminInitiateAuth` scoped to the pool — without it login returns
AccessDenied. The app client allows `ALLOW_ADMIN_USER_PASSWORD_AUTH` for the same reason.
JWT validation for all other endpoints uses only the public JWKS — no credentials.

### Config: secrets in Secrets Manager, non-secrets as public env

There are two kinds of runtime configuration, with no overlap:

- **Public env** — non-sensitive identifiers passed to the backend and Lambda as
  plain environment variables: `S3_ASSETS_BUCKET`,
  `SQS_IMAGE_OPTIMIZATION_QUEUE_URL` (plus the Lambda's `BUCKET_NAME` /
  `SQS_QUEUE_URL`). These are not secrets; IAM protects the resources.
- **Secrets** — values that must stay private, read from Secrets Manager.

Secrets come from two maps in `modules/app_config`, keyed by the container
environment-variable name:

- `secret_keys` — secrets **created by Terraform** (the six Cognito values).
- `external_secrets` — secrets that **already exist** in Secrets Manager,
  supplied per environment (`PRIMARY_JDBC_URL` by default, plus anything else
  you add). Each one is looked up at plan time, so a missing secret fails the
  plan instead of booting with an empty value.

The name is `<PREFIX><SECRET_KEY>`, where the prefix is `PROD/` for prod and
`DEV/` for dev:

| Secret name (prod / dev) | Container env var | Created by |
|---|---|---|
| `PROD/COGNITO/CLIENT_ID` / `DEV/COGNITO/CLIENT_ID` | `COGNITO_CLIENT_ID` | `modules/cognito` |
| `PROD/COGNITO/CLIENT_SECRET` / `DEV/COGNITO/CLIENT_SECRET` | `COGNITO_CLIENT_SECRET` | `modules/cognito` |
| `PROD/COGNITO/USER_POOL_ID` / `DEV/COGNITO/USER_POOL_ID` | `COGNITO_USER_POOL_ID` | `modules/cognito` |
| `PROD/COGNITO/REGION` / `DEV/COGNITO/REGION` | `COGNITO_REGION` | `modules/cognito` |
| `PROD/COGNITO/ISSUER_URI` / `DEV/COGNITO/ISSUER_URI` | `COGNITO_ISSUER_URI` | `modules/cognito` |
| `PROD/COGNITO/JWK_SET_URI` / `DEV/COGNITO/JWK_SET_URI` | `COGNITO_JWK_SET_URI` | `modules/cognito` |
| `PROD/PRIMARY_JDBC_URL` / `DEV/PRIMARY_JDBC_URL` | `PRIMARY_JDBC_URL` | external (pre-existing) |

Create the JDBC secret and its value in Secrets Manager for each environment
(`PROD/PRIMARY_JDBC_URL` or `DEV/PRIMARY_JDBC_URL`). Terraform looks up the
secret metadata. The services fetch the JDBC URL at runtime.

The canonical env-var => secret-key maps live once in `modules/app_config`, not
in each environment root. They drive two things:

1. the backend launch template (secret names and target container env var names),
2. the backend IAM read allowlist.

Terraform passes the primary JDBC secret ARN to the image optimizer. The Lambda reads the value from Secrets Manager at runtime.

At boot, user-data calls `secretsmanager:GetSecretValue` for each allowlisted
secret through the instance profile, writes the configured environment variable
names to `/etc/backend.env` (mode `600`), and starts the container with
`docker run --env-file`. Secret values never appear in Terraform, the launch
template, tfvars, CI variables, `docker run` arguments, or cloud-init logs.

The instance role is granted `secretsmanager:GetSecretValue` +
`DescribeSecret` on exactly those ARNs — **no `ListSecrets`** permission.

Both prod and dev deployments get the unprefixed env vars from the launch
template; the app never calls Secrets Manager on those servers. Local
development uses the same unprefixed `COGNITO_*` names: a local-only Spring
resolver (`LocalCognitoSecretsEnvironmentPostProcessor`) reads any missing value
from the matching `DEV_*` secret using the developer's default AWS credentials.

Spring Boot sees clean keys, so `application.yml` can use either relaxed
binding or explicit placeholders:

```yaml
spring:
  security:
    oauth2:
      resourceserver:
        jwt:
          issuer-uri: ${COGNITO_ISSUER_URI}
          jwk-set-uri: ${COGNITO_JWK_SET_URI}
cognito:
  region:         ${COGNITO_REGION}
  client-id:      ${COGNITO_CLIENT_ID}
  client-secret:  ${COGNITO_CLIENT_SECRET}
  user-pool-id:   ${COGNITO_USER_POOL_ID}
```

Dev's six Cognito secrets (plus the app secrets above) and IAM permissions are created, but dev runs no servers yet.
Outputs: `cognito_user_pool_id`, `cognito_client_id`, `cognito_issuer_uri`,
`cognito_jwks_uri`, `cognito_secret_names`, `cognito_secret_arns`.

Notes:
- Run locally: `./gradlew bootRun` — the `local` profile resolves the six
  `DEV_*` secrets automatically into `COGNITO_*` via
  `LocalCognitoSecretsEnvironmentPostProcessor`. Your AWS identity needs
  `secretsmanager:GetSecretValue` on those six Cognito secrets, plus the pool's
  `AdminCreateUser`/`AdminSetUserPassword` for the seeded-users sync. Exported
  `COGNITO_*` values take precedence. Dev servers use the launch template, like
  prod.
- The old single-JSON secret (`vestio/cognito-client-secret`) is no longer used
  by the backend.
- Pool sign-up email and password-recovery email are disabled in Cognito. The
  backend sends confirmation PINs and welcome emails through Resend.
- Set `deletion_protection = "ACTIVE"` on the pool input when prod is stable.
- Secret values still live in the Terraform state — keep state in the encrypted,
  locked S3 bucket and never commit it.

## The image-optimizer Lambda

`listing_processor_image_tag` has no default. Set it in the shared `release.tfvars`
to the tag already pushed to ECR. Plan fails
when the variable is missing, null, or empty, and the function is always created
from `<image_optimizer_ecr_repository_uri>:<listing_processor_image_tag>`.

### Releases: versions + `live` alias (blue-green flip)

The function is published (`publish = true`), so every image/config change creates
an immutable Lambda version. The SQS event source mapping does **not** invoke
`$LATEST`; it invokes the **`live` alias**, which points at the current version:

- `terraform apply` with a new image: new version published → alias moved → SQS
  starts delivering to the new version.
- Rollback = move `live` back to the previous version (alias update in place, a
  few seconds). Messages buffered in SQS are not lost.
- In-flight batches finish on the version they started on; new batches use the alias.
- `module.image_optimizer.lambda_version` / `lambda_alias_arn` expose the current
  version and alias for CI and dashboards; CloudWatch also records the alias as a
  metric dimension so blue (old) vs green (new) error rates can be compared.

Published versions are never deleted automatically — prune old ones once no alias
points at them.

The Lambda consumes listing image events from SQS, writes WebP renditions to S3, and updates listing status in PostgreSQL once the renditions are ready.

The existing Lambda execution role has `secretsmanager:GetSecretValue` on its environment's JDBC secret. For a customer-managed KMS key, it also gets `kms:Decrypt` on that key, scoped to the secret's encryption context. The KMS key policy must allow the role to use this grant. The Lambda must be able to reach the PostgreSQL endpoint from its runtime network.

## backend ASG (prod only)

Instances boot with Docker, authenticate to ECR, pull
`vestyy/backend:<backend_image_tag>`, and run it on port **80 → 8080**,
logging to `/var/log/backend`.

### Grafana Cloud Alloy

Production launch templates install Alloy **1.23.0** as a host systemd service,
one collector per instance. Configuration is owned by Terraform; Fleet Management
remote configuration is disabled. `alloy_version` pins the RPM release. Packages
come from Grafana's HTTPS repository with package and repository GPG checks enabled.

The checked-in production connection uses metrics tenant `3865881` at
`https://prometheus-prod-32-prod-ca-east-0.grafana.net/api/prom/push` and logs tenant
`1928608` at `https://logs-prod-018.grafana.net/loki/api/v1/push`. These IDs and URLs
are public configuration, not credentials. `envs/prod/grafana.tf` reads metadata
for the existing **`PROD/GRAFANA_ALLOY_TOKEN`** secret and grants the EC2 role
`GetSecretValue` only on that ARN. Customer-managed KMS keys also get a decrypt
grant restricted to the secret's encryption context; the key policy must allow
the role. **`PROD/GRAFANA_ACCESS_POLICY_TOKEN` is not used by Alloy.** Neither
token belongs in the backend container, app-config secret map, user-data, tfvars
or Terraform state. Terraform never reads the token value.

Save the Alloy token as a plaintext SecretString, or as a JSON object with a
`GRAFANA_ALLOY_TOKEN` (or `token`) key. It needs metrics and logs write permissions;
Grafana's generated `set:alloy-data-write` scope includes telemetry writes. Revoke
any token exposed outside Secrets Manager and replace its secret value before
deployment. EC2 fetches the current token into a root-owned, Alloy-group-readable
`0640` file, marked secret in Alloy. The fetch also runs before every Alloy start;
after rotating a token, restart Alloy on each existing instance. A failed fetch
does not overwrite the previous local token, but prevents that Alloy start until
retrieval succeeds. No runtime secret is passed on a command line.

Alloy uses the supplied Linux Server integration pipeline, collecting Linux
metrics every **60 seconds** and system journal logs with a **12-hour** lookback.
The metric pipeline drops `node_scrape_collector_*` series and detects the host
resource ID through the ordered environment/EC2/Azure/GCP/system detectors.
Metrics and journal logs use the hostname as `instance`, with the job
`integrations/node_exporter`; metrics also carry the detected `host_id`. Journal
entries retain unit, boot ID, transport and level labels. The Alloy user joins
the `adm` and `systemd-journal` groups to read the journal.

Alloy also tails `/var/log/backend/app.log` and `/var/log/cloud-init-output.log`.
Application stack traces are grouped by timestamp. These file streams retain
their EC2 ID `instance` labels and their `backend` / `cloud-init` jobs. All outgoing
metrics and logs include environment, service, region, ASG and a shared
`ec2_instance_id` label from IMDSv2 for correlation across sources. Narrow file
ACLs allow the Alloy user to read existing and newly created application logs.
State and the metrics write-ahead log
use the packaged service's `/var/lib/alloy/data` directory. Unsent data on an
instance is not durable after that instance is terminated. This configuration
does not add application metrics or traces; Spring Boot still exposes health only.

Bootstrap queues a separate retrying `vestyy-alloy-setup` service, so telemetry
package/secret failures do not stop backend startup. Its output is appended to the
existing CloudWatch-forwarded bootstrap log. CloudWatch forwarding remains active.
Alloy uses outbound HTTPS; it needs no additional ingress rule, public UI or ALB
route. Other backend module consumers default to no Alloy installation.

This is local infrastructure configuration, not confirmation of a deployment.
Before deployment, run validation and review a complete production plan using
`release.tfvars`. The expected changes include the secret metadata lookup, EC2
read policy, launch-template version and ASG rolling refresh. Follow the apply
policy above; verify the existing secret, network reachability and token scopes.
On an approved rollout, check `systemctl status vestyy-alloy-setup alloy`,
`journalctl -u alloy`, successful ingestion in Grafana Explore and instance labels
across replacements. Install the Linux Server integration's dashboards in Grafana
Cloud separately. No dashboards, remote pipelines or AWS integration are provisioned here.

Local checks (no AWS writes):

```bash
terraform fmt -check -recursive
terraform -chdir=modules/backend init -backend=false -input=false
terraform -chdir=modules/backend validate
terraform -chdir=modules/backend test
terraform -chdir=envs/prod init -backend=false -input=false
terraform -chdir=envs/prod validate
terraform -chdir=envs/prod test
python3 -m unittest discover -s scripts/tests -p test_alloy_bootstrap.py -v
```

### Backend runtime

- **CloudWatch logs:** the CloudWatch agent forwards `/var/log/backend/app.log`
  and `/var/log/cloud-init-output.log` to `/aws/ec2/backend`, retained for seven
  days. Streams are named `<instance-id>/app` and `<instance-id>/cloud-init`;
  application stack traces are grouped with their timestamped log entry. The
  agent starts before secret retrieval and container startup and is enabled on
  reboot. Applying this launch-template change triggers the ASG's rolling
  instance refresh. Dev has no ASG, so this takes effect when promoted and
  applied to prod.
- **Health check:** path `/actuator/health/readiness`, matcher `200`. Spring Boot
  exposes health, liveness and readiness without authentication, with status only.
  The readiness probe checks application availability without coupling instance
  replacement to shared dependencies such as the database. Publish the backend
  image with Actuator and promote its release tag with this ALB configuration.
- **HTTPS:** production uses `api.vestyy.com` through CloudFront, with HTTPS to the ALB (see below).
- **Secrets:** `backend_environment` is for non-secret values only (it is merged
  with `public_environment`). Runtime secrets are fetched from Secrets Manager at
  boot (see the secrets section above). The `CONTAINER_ENV_NAME = "SECRET_KEY"`
  maps live once in `modules/app_config`: `secret_keys` for Terraform-created
  secrets and `external_secrets` for pre-existing ones (supplied per environment
  via tfvars). The environment prefix is added to each secret key automatically,
  and the same maps drive the launch template and the instance-role read
  permissions. Dev has no ASG yet, so there they drive IAM only. Never add
  secret values to tfvars, CI variables, or the launch template.

### Production backend domain and CloudFront

Production traffic follows `https://api.vestyy.com` → CloudFront + AWS WAF → HTTPS ALB →
backend ASG. Dev has no backend ALB/ASG or backend domain records.

`envs/prod/backend_edge.tf` looks up the **existing public hosted zone** for
`vestyy.com`; it does not manage the domain registration, recreate the zone, or
change unrelated DNS records. The domain's registered nameservers must delegate
to this hosted zone, and ACM validation requires public DNS to resolve correctly.

Terraform always requests two DNS-validated ACM certificates for
`api.vestyy.com`: one in `ca-central-1` (the ALB region) and one in `us-east-1`
(required by CloudFront). A single validation CNAME is shared by both certificates
in the same AWS account. Keep it for automatic renewal. The A and AAAA alias
records point the API hostname to CloudFront after deployment.

The configuration is controlled by these production variables:

| Variable | Default / behavior |
|---|---|
| `backend_domain_name` | `api.vestyy.com` |
| `backend_hosted_zone_name` | `vestyy.com`, an existing public zone |
| `backend_waf_rate_limit` | 2,000 requests per viewer IP over five minutes |

No certificate ARNs are supplied by users or CI. Terraform creates both
certificates, waits for DNS validation, and wires their ARNs into the ALB and
CloudFront. The ARNs are exported as `backend_acm_certificate_arn` and
`backend_cloudfront_acm_certificate_arn` for inspection. Any pre-existing ACM
validation CNAME must be explicitly reconciled before apply; Terraform does not
silently overwrite existing DNS records.

CloudFront redirects HTTP to HTTPS and allows all API methods. Its managed
`CachingDisabled` policy and zero error-cache TTLs prevent response caching;
`AllViewer` forwards authentication headers, cookies, query strings, and `Host`.
Forwarding the API hostname is required for origin certificate validation while
connecting to the ALB's AWS DNS name. Clients should use `backend_url`, not the
raw CloudFront hostname. Edge locations use `PriceClass_100` (North America and
Europe); users elsewhere can still connect. CloudFront adds usage charges.

The ALB accepts HTTPS only from the AWS-managed CloudFront origin-facing prefix
list. Port 80 ingress is removed. Its HTTPS listener returns 403 unless the
request contains our distribution's generated verification header. The random
header value is sensitive and stored in Terraform state; do not publish it or
saved plans. This prevents another CloudFront distribution from bypassing ours.
The ALB-to-instance hop remains HTTP inside the VPC, restricted by security groups.

`envs/prod/backend_waf.tf` attaches a `CLOUDFRONT` WAFv2 web ACL in `us-east-1`
directly to the backend distribution. It allows public requests by default and
enforces AWS managed Common, Known Bad Inputs, and Amazon IP Reputation rules,
plus an IP rate rule that blocks excessive requests. Rate limiting is approximate;
clients sharing a NAT share the allowance. Adjust `backend_waf_rate_limit` for
expected traffic before deployment.

The Common rule set's `SizeRestrictions_BODY` rule counts instead of blocking so
legitimate image uploads and API payloads above 8 KiB can pass. `GenericLFI_BODY`
also counts, then a label-based rule at priority 11 reapplies its block except
for multipart `POST`/`PUT` requests to `/api/listings/{UUID}/assets`. Binary image
bytes can match traversal patterns; the backend still enforces authentication,
listing ownership, allowed image types, and size limits. This is not an early
Allow rule: all other managed protections and the IP rate limit still apply.
Body inspection covers CloudFront's default
first 16 KiB, not an entire large upload. See the
[AWS managed rule reference](https://docs.aws.amazon.com/waf/latest/developerguide/aws-managed-rule-groups-baseline.html).
CloudWatch WAF counters are enabled; sampled requests are disabled to avoid
retaining API credentials or payloads. Full WAF request logging is not configured.
Review managed-rule false positives against normal authenticated requests,
profile uploads, and CORS before rollout. WAF adds usage charges. The ACL ARN is
exported as `backend_waf_web_acl_arn`.

The deployment identity needs permissions for Route 53 records/zone lookup,
ACM in both regions, CloudFront, WAFv2 in `us-east-1`, and the existing ALB/security-group operations.
Certificate validation and CloudFront deployment can take several minutes.
Changing ALB ingress can briefly interrupt direct clients during migration;
switch application configuration to `backend_url` and review the full prod plan.
Apply still requires explicit approval under the policy above.

Plan-only tests use mock providers and require no AWS credentials:

```bash
terraform -chdir=envs/prod init -backend=false -input=false
terraform -chdir=envs/prod test -no-color
terraform -chdir=modules/backend init -backend=false -input=false
terraform -chdir=modules/backend test -no-color
```

After an approved deployment, verify `backend_url` over HTTPS, HTTP redirection,
authenticated requests and CORS preflight, and that direct ALB requests cannot
reach the application. Update backend CORS/frontend API settings separately if
their current hostname allowlists require it.

## Assets through CloudFront

Both environments always create a dedicated CloudFront distribution for their
application assets bucket; there is no enable/disable flag:

| Environment | Bucket | Public image base URL |
|---|---|---|
| prod | `vestyy-prod-assets` | `https://static.vestyy.com` |
| dev | `vestyy-dev-assets` | `https://dev.static.vestyy.com` |

Each environment’s `assets_edge.tf` provisions
a DNS-validated ACM certificate in `us-east-1` and A/AAAA aliases in the existing
`vestyy.com` Route 53 zone pointing to the assets distribution. Keep the ACM
validation CNAME for renewal. Existing DNS records must be reconciled before
apply; Terraform does not silently overwrite them. The Terraform state bucket
is not an application origin.

CloudFront signs S3 requests with Origin Access Control (OAC). Each assets
bucket blocks all public access and grants only this distribution `GetObject`
for the existing listing rendition and profile-image patterns and all objects under
`static/` (including the email logo at `https://static.vestyy.com/static/logo.png`).
Other objects, including unrelated `users/` files, are not exposed. Authenticated
backend/Lambda S3 access and presigned S3 uploads continue to use the bucket.
CloudFront accepts GET/HEAD only and redirects HTTP to HTTPS.

**Migration requirement before applying:** update the application's public image
URL generation to use its environment’s `assets_url` output plus the unchanged
S3 object key.
Existing anonymous S3 image URLs will return 403 once this change is applied;
this repository does not change application code or stored URLs. For a staged
rollout, deploy the distribution and migrate image URLs before removing the
existing public S3 grants. Review and explicitly approve that rollout plan.

The cache varies by `Origin` for S3 CORS responses, forwards no viewer cookies or
query strings, and caches successful responses for one day by default, respecting
origin cache headers up to one year (minimum TTL zero). Use new object keys when
replacing images, or invalidate their paths using `assets_cloudfront_distribution_id`.
Private S3 presigned download URLs must continue to use S3 directly; they cannot
be converted into public CloudFront URLs. CloudFront adds usage charges.

Plan-only storage access tests (no AWS credentials required):

```bash
terraform -chdir=modules/storage init -backend=false
terraform -chdir=modules/storage test -no-color
```

## S3 folder placeholders

S3 has no real folders; zero-byte `static/`, `listings/`, `users/` objects are created
only so the prefixes render in the console. Disable with
`create_folder_placeholders = false` on the storage module if undesired.

## Cost notes

- Listing WebP images and thumbnails are served through CloudFront in both environments. Public ACLs are blocked.
- Noncurrent object versions expire after 90 days (`noncurrent_version_expiration_days`).
- ASG defaults: 1–4 × `t3.small`, CPU target tracking at 60%.
- Dev has **no** EC2/ALB; realtime adds usage-based AppSync and CloudWatch costs.

## Chat and live notifications — AppSync Events

`modules/realtime` creates a dedicated Event API in each environment:
`dev-realtime` and `prod-realtime`, in the configured AWS region.
It creates the `chat` and `notifications` namespaces, error-level CloudWatch
logging with seven-day retention, and four CloudWatch alarms per environment.
There are no additional chat servers, Redis clusters, Lambda authorizers, or
connection tables. AppSync operations, connection minutes, transfer, logs, and
alarms are usage-billed; alarms can be a meaningful part of a small dev bill.

### Authorization and channels

- Connect and subscribe with a token from that environment's existing Cognito
  pool and app client. Never expose the app client secret to the browser.
- Each user subscribes to `/chat/{cognitoSub}` and
  `/notifications/{cognitoSub}` over one WebSocket connection. Use the Cognito
  `sub`, not the application's database user ID unless they are identical.
- The shared `onSubscribe` handler allows only an exact match to the authenticated
  user's channel. Other users, namespace subscriptions, wildcard subscriptions,
  and extra path segments are rejected.
- Only IAM-authenticated publishers may publish. The existing backend role gets
  `appsync:EventPublish` on its environment's two namespace ARNs, with no
  connect/subscribe or cross-environment grants. Privileged account IAM principals
  can still publish if their own policies grant access.
- Backend publishers use signed HTTPS requests (SigV4 service `appsync`), not
  WebSockets. No API keys or long-lived AWS keys are added.

### Configuration

Terraform exposes `realtime_api_id`, `realtime_api_arn`,
`realtime_http_endpoint`, `realtime_websocket_endpoint`,
`realtime_namespace_arns`, and `realtime_backend_environment` in both environments.
Custom domains serve both transports: `appsync.vestyy.com` for prod and
`dev.appsync.vestyy.com` for dev. The realtime module manages a DNS-validated
ACM certificate in `us-east-1`, the AppSync domain/API association, and a CNAME
in the existing `vestyy.com` public zone. Endpoint outputs and backend environment
variables use these domains.

The HTTP endpoint includes `/event`; the WebSocket endpoint includes
`/event/realtime`. The frontend must use the AppSync Events protocol/client,
including its authentication handshake, rather than a generic chat protocol.

After applying each environment, configure the frontend build with the matching
`realtime_http_endpoint` as `NEXT_PUBLIC_APPSYNC_EVENTS_HTTP_ENDPOINT` and
`realtime_websocket_endpoint` as `NEXT_PUBLIC_APPSYNC_EVENTS_WEBSOCKET_ENDPOINT`,
then redeploy. These public Next.js variables are embedded at build time.
For prod, use `https://appsync.vestyy.com/event` and
`wss://appsync.vestyy.com/event/realtime`; for dev, use
`https://dev.appsync.vestyy.com/event` and
`wss://dev.appsync.vestyy.com/event/realtime`.

Prod's backend launch template receives `APPSYNC_EVENTS_HTTP_ENDPOINT` and
`APPSYNC_EVENTS_REGION` as non-secret environment variables. Dev still has no
backend servers: use `realtime_backend_environment` to configure local/dev
publishing and a suitably scoped developer role. Do not assume local credentials
automatically have the EC2 service role's permissions.

Set `realtime_alarm_actions` to existing SNS topic ARNs to deliver alarm and
recovery notifications. The default empty list creates visible CloudWatch alarms
without sending notifications. HTTP `4XXError`/`5XXError` alarms detect one error
within five minutes; each namespace's `SubscribeClientError` alarm detects ten
rejections within five minutes. These use the Event API dimensions
`EventAPIId` and, for subscriptions, `ChannelNamespaceName`.

Handlers do not log message bodies or tokens. Keep logging at `ERROR`; AWS may
include request/error context in service logs, so treat log access as sensitive.

### Application work and delivery contract

This repository provisions transport and access control. The backend and frontend
still need their chat/notification integration:

1. Authorize the action and recipients in the backend.
2. Save messages/notifications and an outbox record in one PostgreSQL transaction.
3. Have a backend worker publish committed outbox entries and retry failures,
   including per-event failures returned in an otherwise successful HTTP response.
4. Include stable event IDs; clients deduplicate retries and fetch missed updates
   and unread counts over the existing HTTP API after reconnecting.
5. Monitor outbox age and terminal failures in the backend. Transport alarms cannot
   detect a worker that has stopped publishing.

AppSync Events does not provide chat history or offline notification replay.
Notifications while the app is closed need Web Push/mobile push as a separate
delivery path. Attachments remain in S3; publish references rather than file data.

### Validation and rollout

AppSync Events resources require the AWS provider upgrade from 5.100.0 to the
pinned 6.12.0. Review both complete environment plans for provider migration
changes as well as the realtime additions. Backend environment changes update the
prod launch template; existing instances need the normal backend rollout to pick
up the new variables.

```bash
terraform fmt -check -recursive
terraform -chdir=envs/dev init -backend=false -input=false
terraform -chdir=envs/dev validate
terraform -chdir=envs/prod init -backend=false -input=false
terraform -chdir=envs/prod validate
node --test modules/realtime/tests/private-subscription.test.mjs
terraform -chdir=modules/realtime init -backend=false -input=false
terraform -chdir=modules/realtime test
```

For deployment review, initialize each environment's configured backend and run
`terraform plan` with its real configuration. Use the existing manual approval
policy before any apply. After an approved dev deployment, verify own-channel
subscriptions, rejection of other-user/wildcard subscriptions and browser
publishing, IAM publishing to both namespaces, and reconnect recovery before
promoting to prod. Local JavaScript tests verify authorization decisions, not the
AWS-hosted runtime or end-to-end delivery.


## Public runtime configuration — Parameter Store

Parameter Store contains only shared, non-secret infrastructure values as
Standard `String` parameters under `/DEV/` and `/PROD/`, matching the uppercase
environment prefixes used by Secrets Manager (for example, `/DEV/AWS_REGION`).
Parameter names have no `vestio` prefix:

- `AWS_REGION`, `S3_ASSETS_BUCKET`, and `SQS_IMAGE_OPTIMIZATION_QUEUE_URL`
- Cognito public identifiers, region, issuer URI, and JWK set URI
- `APPSYNC_EVENTS_HTTP_ENDPOINT` and `APPSYNC_EVENTS_REGION`

Do not store `NEXT_*` variables or service-specific settings in Parameter Store.
Backend overrides, `BUCKET_NAME`, and `LOGGING_FILE_NAME` are passed directly to
the backend container. Lambda settings (including prefixes, watermark, `APP_ENV`,
and JDBC secret metadata) are passed directly through its environment block.
Frontend builds must receive their `NEXT_*` settings through their deployment
configuration; existing Cognito and realtime Terraform outputs supply the
infrastructure values needed to configure those builds.

The module allows only the shared keys listed above. Terraform outputs
`public_parameter_names` and `public_parameter_paths` retain the legacy `backend`
group for compatibility. Terraform resource addresses stay the same, but shared
parameters are renamed from `/vestio/dev/<ENV_VAR>` and `/vestio/prod/<ENV_VAR>`
to `/DEV/<ENV_VAR>` and `/PROD/<ENV_VAR>`. This replaces the existing parameters
and updates the backend role’s read permissions. The next approved apply also
removes previously managed frontend parameters, optimizer parameters, and
backend-specific parameters. Review these changes in each environment’s plan
before applying, and update external readers to use the new paths.

The backend role can read the shared parameters individually or by path. Local
users need an AWS identity with read access to the environment root. Known
credential keys and names configured as secrets are rejected. Cognito's legacy
Secrets Manager entries remain for compatibility; secrets such as the Cognito
client secret and JDBC URL stay in Secrets Manager.

To load shared infrastructure defaults for a local backend, authenticate AWS CLI
and run this helper from the backend working directory:

```bash
python3 /home/youssef-laarossi/Documents/aws-infra/scripts/run-with-public-config.py \
  --environment dev --service backend --region ca-central-1 --profile YOUR_PROFILE \
  -- ./gradlew bootRun
```

The helper reads direct `String` parameters, preserves caller overrides, and
passes values to the child process without printing them or evaluating shell
exports. It fails if the path is empty or cannot be read. Supply service-specific
settings separately and keep the existing secret resolution for
`COGNITO_CLIENT_SECRET`, `PRIMARY_JDBC_URL`, and other secrets. The helper does not
support frontend or optimizer service maps.

Terraform changes require a reviewed plan and explicit environment approval
before apply. The local helper and validation tests perform no SSM writes.

### Public profile images

User images reuse the existing environment assets bucket (`vestyy-dev-assets`
or `vestyy-prod-assets`), under `users/{userId}/profile/{randomUuid}.{jpg|png|webp}`.
The storage bucket policy grants `GetObject` only for these image paths,
in addition to the existing listing-image paths, through CloudFront OAC in both
environments. Other user assets remain private.
The backend service role already has S3 read/write/delete permission. Profile
uploads are synchronous backend-to-S3 writes and do not publish to the optimizer
queue or introduce bucket notifications.

Generate and review plans for each environment before deployment, with the
required `listing_processor_image_tag` configured. Review any unrelated optimizer
changes separately and follow the existing apply policy.

### Backend-owned account confirmation

The backend sends confirmation PINs and welcome messages through Resend. Cognito
has no automatic verified attributes and account recovery is `admin_only`, so
signup and forgot-password do not send Cognito email. Email MFA is not enabled.
The backend validates its latest stored PIN before calling `AdminConfirmSignUp`
and `AdminUpdateUserAttributes` with `email_verified=true`. Its role also permits
`AdminGetUser` to recover a partially completed confirmation. These actions are
scoped to the environment's user pool. Password recovery uses the backend-owned flow rather than Cognito's
`ForgotPassword` email delivery. The backend role additionally permits
`AdminSetUserPassword` and `AdminUserGlobalSignOut` on this pool for reset
completion and session revocation. Resend delivers both reset codes and password
change notifications.

## Dedicated email Lambda

`modules/email_lambda` deploys a Java container Lambda with a versioned `live`
alias. Both environments reference the separately released `vestyy/email-function` ECR
image. `email_function_image_tag` is required and has no default; set it in the shared
`release.tfvars` and publish that image before apply. Missing, empty, or
invalid email tags fail planning. The functions are named `dev-email-function`
and `prod-email-function`. Backend image tags also require an explicit value.
The shared ECR repository is manually managed, like the other service repositories.
The new service source is the sibling `email-function` project.

The function reads only `${secret_name_prefix}RESEND_API_KEY` from Secrets Manager;
backend external-secret maps filter out `RESEND_API_KEY` in both environments.
The backend invokes the Lambda without provider credentials or templates. Its sender and site are
`email_from` and `email_site_url`. Both caller roles get scoped invoke access to
the alias; backend Parameter Store/production environment and optimizer environment
receive `EMAIL_LAMBDA_FUNCTION_NAME`.

Direct asynchronous requests retry function errors twice, expire after 600 seconds,
and send exhausted events to an encrypted SQS failure destination with 14-day
retention. A CloudWatch alarm flags a nonempty queue (no paging actions configured).
Failed-event records contain recipient data and may contain expired PINs; restrict
access and handle redrives accordingly. The Lambda skips expired PINs. Initial
invocation failures after the caller's database commit are logged but have no
outbox-backed replay. Apply policy above still applies: review a plan and obtain
explicit approval for the environment and expected changes before any apply.
