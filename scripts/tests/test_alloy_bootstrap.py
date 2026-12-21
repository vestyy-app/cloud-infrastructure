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
        cls.bootstrap = render_template("alloy-bootstrap.sh.tpl", {
            "config": cls.config, "region": "ca-central-1",
            "grafana": {
                "metrics_url": "https://metrics.example.com/api/prom/push",
                "metrics_id": "12345",
                "logs_url": "https://logs.example.com/loki/api/v1/push",
                "logs_id": "67890",
                "fleet_url": "https://fleet.example.com",
                "fleet_id": "13579",
                "token_arn": "arn:aws:secretsmanager:ca-central-1:123456789012:secret:PROD/GRAFANA_ALLOY_TOKEN-abcdef",
            },
        })

    def test_rendered_shell_syntax(self):
        subprocess.run(["bash", "-n"], input=self.bootstrap, text=True, check=True)

    def run_bootstrap(self, aws_status=0):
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
printf '// generated base config\\n' > config.alloy
''')
            scripts = {
                "yum": "#!/bin/sh\nexit 0\n",
                "aws": '#!/bin/sh\nprintf "%s\\n" "glc_fake_test_token"\nexit "$TEST_AWS_STATUS"\n',
                "curl": '#!/bin/sh\ncat "$TEST_INSTALLER"\n',
                "hostname": "#!/bin/sh\necho test-host\n",
                "nohup": """#!/bin/sh
set -eu
[ "$GCLOUD_RW_API_KEY" = "glc_fake_test_token" ]
[ "$GCLOUD_FM_COLLECTOR_ID" = "test-host" ]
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
            script = self.bootstrap.replace("/opt/grafana-alloy", str(run_dir))
            result = subprocess.run(
                ["bash", "-euo", "pipefail"], input=script + "\nwait\n", text=True,
                capture_output=True, env={
                    **os.environ, "PATH": str(bin_dir) + ":" + os.environ["PATH"],
                    "TEST_AWS_STATUS": str(aws_status), "TEST_INSTALLER": str(installer),
                    "TEST_CAPTURE": str(root / "started"),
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

    def test_secret_failure_stops_before_install_or_run(self):
        status, started, config = self.run_bootstrap(aws_status=1)
        self.assertNotEqual(status, 0)
        self.assertFalse(started)
        self.assertEqual(config, "")


if __name__ == "__main__":
    unittest.main()
