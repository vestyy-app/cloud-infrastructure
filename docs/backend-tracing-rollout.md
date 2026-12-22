# Backend OpenTelemetry rollout

This change is based on the current `dev` branch's official Alloy binary
installer and Linux Server integration. It retains that flow and Fleet setup.
It does not restore the older RPM, custom systemd service or token-file setup.

The backend image contains checksum-pinned OpenTelemetry Java agent 2.34.0,
enabled by default, with traces, application metrics and logs exported over OTLP.
The image also enables Micrometer and Spring Boot Actuator registry
instrumentation, routing Spring Boot metrics through the same agent SDK/exporter.
The agent owns HTTP/JDBC/client spans and trace/span MDC; there is no second
application tracing exporter. Micrometer and agent metrics can overlap, so select
the intended metric/scope in dashboards rather than adding both together.
Production's optional `grafana_cloud.otlp` connection supplies:

- Service `vestyy-backend`, namespace `vestyy`, environment `prod` and image tag.
- Private HTTP/protobuf receiver at `http://host.docker.internal:4318`.
- Grafana Cloud endpoint `https://otlp-gateway-prod-ca-east-0.grafana.net/otlp`,
  OTLP instance `1970835`.

The container's host-gateway alias reaches Docker's host-side bridge. Bootstrap
derives that bridge address and exports `ALLOY_OTLP_LISTEN_ADDRESS` only to Alloy.
No OTLP ingress rule, ALB route or public receiver is added.

Bootstrap appends `backend-otel.alloy.tpl` after the unchanged Linux integration.
Alloy receives all three signals, detects host identity in the same order as that
integration, batches the data and forwards it using the existing host-only
`GCLOUD_RW_API_KEY`. Terraform reads secret metadata only. The existing token
must allow `traces:write`, `metrics:write` and `logs:write`; it never enters the
backend container. Queues/retries are bounded and memory-only.

Existing host metrics, journal logs and CloudWatch file forwarding continue.
Production's application file collector has no targets when OTLP is enabled,
so application logs are not sent to Grafana twice. Bootstrap and journal logs
continue through the existing file/journal collectors. Native OTLP log trace/span fields correlate
request logs with traces. Parent-based sampling preserves incoming W3C context;
all three signals being enabled does not mean every request is sampled or every
business method is automatically instrumented.

## Validation and rollout boundary

- Java 25 backend packaging, 13 focused logging/authentication tests and format
  checks passed. The Docker image ran as its existing non-root user.
- Backend module mock plan tests: 9 passed; production mock tests: 7 passed.
- Bootstrap tests: 4 passed, including append ordering, private bridge export,
  installer compatibility and secret failure without printing the token.
- Both environment validations and Terraform formatting passed.
- A real backend container with isolated H2 sent HTTP/JDBC traces, JVM/HTTP/DB
  metrics and correlated application logs through the appended Alloy pipeline
  to a local mock OTLP endpoint. Service/namespace/host attributes, incoming HTTP
  parent context and authentication matched. No live Grafana token was used.
- A read-only plan against the current dev state with `release.tfvars` reported
  **no changes**. Dev has no backend ASG; this commit does not deploy the
  production receiver simply by being pushed to dev.

Release the backend image, review the appropriate image tag and token scopes,
then promote the infrastructure through the normal production process. Regenerate
and review the complete production plan under `AGENTS.md` before any apply.
This change does not assert a published image, deployed production collector or
verified live Grafana ingestion. The frontend retains Vercel observability and
uses production browser Faro plus Next.js `@vercel/otel`. Its server exporter
must reach the same Grafana stack. W3C `traceparent` joins browser → Next.js →
backend spans into one request trace; see `web-app/doc/observability.md` in the
combined workspace. The Micrometer bridge settings require a new backend image;
the earlier validation results above predate that addition.

The Micrometer addition was separately checked on 2026-12-21 using the updated
Docker image and an isolated H2 backend through local Alloy to a mock OTLP
endpoint. Micrometer instrumentation-scope metrics, incoming HTTP parent context,
JDBC spans and trace-correlated application logs passed. This used the existing
packaged backend JAR; no production PostgreSQL or live Grafana ingestion was tested.
