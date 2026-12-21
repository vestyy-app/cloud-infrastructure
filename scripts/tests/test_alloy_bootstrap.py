"""Local bootstrap checks: fake AWS responses, no credentials or AWS writes."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


def render_template(name, variables):
    expression = "jsonencode(templatefile(%s, jsondecode(%s)))" % (
        json.dumps(str(ROOT / "modules/backend/templates" / name)),
        json.dumps(json.dumps(variables)),
    )
    with tempfile.TemporaryDirectory() as directory:
        result = subprocess.run(
            ["terraform", "console", "-no-color"], input=expression + "\n",
            cwd=directory, text=True, capture_output=True, check=True,
        )
    return json.loads(json.loads(result.stdout.strip()))


class AlloyBootstrapTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.config = (ROOT / "modules/backend/templates/config.alloy.tpl").read_text()
        cls.variables = {
            "config": cls.config, "region": "ca-central-1",
            "otel_config": "", "otlp_enabled": False,
            "grafana": {
                "metrics_url": "https://metrics.example.com/api/prom/push",
                "metrics_id": "12345",
                "logs_url": "https://logs.example.com/loki/api/v1/push",
                "logs_id": "67890",
                "fleet_url": "https://fleet.example.com",
                "fleet_id": "13579",
                "environment": "prod",
                "token_arn": "arn:aws:secretsmanager:ca-central-1:123456789012:secret:PROD/GRAFANA_ALLOY_TOKEN-abcdef",
            },
        }
        cls.bootstrap = render_template("alloy-bootstrap.sh.tpl", cls.variables)
        cls.otel_bootstrap = render_template("alloy-bootstrap.sh.tpl", {
            **cls.variables,
            "otlp_enabled": True,
            "otel_config": render_template("backend-otel.alloy.tpl", {
                "otlp": {"endpoint": "https://otlp.example.com/otlp", "instance_id": "13579"},
            }),
        })

    def test_rendered_shell_syntax(self):
        for script in (self.bootstrap, self.otel_bootstrap):
            subprocess.run(["bash", "-n"], input=script, text=True, check=True)

    def run_bootstrap(self, aws_status=0, otlp_enabled=False):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bin_dir = root / "bin"
            bin_dir.mkdir()
            installer = root / "installer.sh"
            installer.write_text('''set -eu
[ "$RUN_ALLOY" = 0 ]
[ "$GCLOUD_RW_API_KEY" = "glc_fake_test_token" ]
[ "$GCLOUD_HOSTED_METRICS_ID" = "12345" ]
[ "$GCLOUD_HOSTED_LOGS_ID" = "67890" ]
[ "$GCLOUD_FM_URL" = "https://fleet.example.com" ]
[ "$GCLOUD_FM_HOSTED_ID" = "13579" ]
[ "$GCLOUD_FM_POLL_FREQUENCY" = "60s" ]
[ "$GCLOUD_FM_LOCAL_ATTRIBUTES" = "{}" ]
[ "$ARCH" = "amd64" ]
[ "$VESTYY_ENV" = "prod" ]
[ "$VESTYY_INSTANCE_ID" = "i-0123456789abcdef0" ]
[ "$VESTYY_LAUNCH_DATE" = "2026-12-21T13:00:00Z" ]
[ -n "$VESTYY_OS_NAME" ]
printf '// generated base config\\n' > config.alloy
''')
            scripts = {
                "yum": "#!/bin/sh\nexit 0\n",
                "docker": "#!/bin/sh\necho 172.17.0.1\n",
                "aws": '#!/bin/sh\nprintf "%s\\n" "glc_fake_test_token"\nexit "$TEST_AWS_STATUS"\n',
                "curl": '''#!/bin/sh
case "$*" in
 */latest/api/token) printf 'fake-imds-token' ;;
 */latest/dynamic/instance-identity/document) printf '%s' '{"instanceId":"i-0123456789abcdef0","pendingTime":"2026-12-21T13:00:00Z"}' ;;
 *) cat "$TEST_INSTALLER" ;;
esac
''',
                "hostname": "#!/bin/sh\necho test-host\n",
                "nohup": """#!/bin/sh
set -eu
[ "$GCLOUD_RW_API_KEY" = "glc_fake_test_token" ]
[ "$GCLOUD_FM_COLLECTOR_ID" = "test-host" ]
if [ "$TEST_OTLP_ENABLED" = 1 ]; then
  [ "$ALLOY_OTLP_LISTEN_ADDRESS" = "172.17.0.1:4318" ]
  [ "$VESTYY_OTLP_ENABLED" = true ]
else
  [ "$VESTYY_OTLP_ENABLED" = false ]
fi
[ "$1" = "./alloy-linux-amd64" ]
[ "$2" = "run" ]
[ "$3" = "./config.alloy" ]
touch "$TEST_CAPTURE"
""",
            }
            for name, body in scripts.items():
                executable = bin_dir / name
                executable.write_text(body)
                executable.chmod(0o700)
            run_dir = root / "alloy"
            script = (self.otel_bootstrap if otlp_enabled else self.bootstrap).replace("/opt/grafana-alloy", str(run_dir))
            result = subprocess.run(
                ["bash", "-euo", "pipefail"], input=script + "\nwait\n", text=True,
                capture_output=True, env={
                    **os.environ, "PATH": str(bin_dir) + ":" + os.environ["PATH"],
                    "TEST_AWS_STATUS": str(aws_status), "TEST_INSTALLER": str(installer),
                    "TEST_CAPTURE": str(root / "started"),
                    "TEST_OTLP_ENABLED": "1" if otlp_enabled else "0",
                },
            )
            self.assertNotIn("glc_fake_test_token", result.stdout + result.stderr)
            config = run_dir / "config.alloy"
            return result.returncode, (root / "started").exists(), config.read_text() if config.exists() else ""

    def test_install_then_append_then_run(self):
        status, started, config = self.run_bootstrap()
        self.assertEqual(status, 0)
        self.assertTrue(started)
        self.assertTrue(config.endswith(self.config + "\n"))
        self.assertEqual(config.count('discovery.relabel "integrations_node_exporter"'), 1)

    def test_otlp_append_and_private_listener(self):
        status, started, config = self.run_bootstrap(otlp_enabled=True)
        self.assertEqual(status, 0)
        self.assertTrue(started)
        self.assertEqual(config.count('otelcol.receiver.otlp "backend"'), 1)
        self.assertIn('metrics = [otelcol.processor.resourcedetection.backend.input]', config)
        self.assertIn('logs    = [otelcol.processor.resourcedetection.backend.input]', config)
        self.assertIn('sys.env("GCLOUD_RW_API_KEY")', config)
        self.assertNotIn('glc_fake_test_token', config)

    def test_secret_failure_stops_before_install_or_run(self):
        status, started, config = self.run_bootstrap(aws_status=1)
        self.assertNotEqual(status, 0)
        self.assertFalse(started)
        self.assertEqual(config, "")


if __name__ == "__main__":
    unittest.main()
