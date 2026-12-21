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
        cls.config = render_template("config.alloy.tpl", {
            "grafana": {
                "metrics_url": "https://metrics.example.com/api/prom/push",
                "metrics_id": "12345",
                "logs_url": "https://logs.example.com/loki/api/v1/push",
                "logs_id": "67890",
                "environment": "prod",
            },
            "region": "ca-central-1", "asg_name": "backend-asg", "service": "backend",
        })
        cls.bootstrap = render_template("alloy-bootstrap.sh.tpl", {
            "config": cls.config, "region": "ca-central-1", "version": "1.23.0",
            "token_arn": "arn:aws:secretsmanager:ca-central-1:123456789012:secret:PROD/GRAFANA_ALLOY_TOKEN-abcdef",
        })
        cls.token_script = cls.bootstrap.split("<<'ALLOY_TOKEN'\n", 1)[1].split("\nALLOY_TOKEN", 1)[0]

    def test_rendered_shell_syntax(self):
        for script in (
            self.bootstrap, self.token_script,
            self.bootstrap.split("<<'ALLOY_SETUP'\n", 1)[1].split("\nALLOY_SETUP", 1)[0],
        ):
            subprocess.run(["bash", "-n"], input=script, text=True, check=True)

    def run_token_fetch(self, secret, aws_status=0):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            # Preserve a prior working token if retrieval or validation fails.
            target = root / "grafana-token"
            target.write_text("glc_existing_test_token")
            bin_dir = root / "bin"
            bin_dir.mkdir()
            for name, body in {
                "aws": '#!/bin/bash\nprintf "%s\\n" "$TEST_SECRET"\nexit "$TEST_AWS_STATUS"\n',
                "chown": "#!/bin/bash\nexit 0\n",
            }.items():
                executable = bin_dir / name
                executable.write_text(body)
                executable.chmod(0o700)
            script = self.token_script.replace("/etc/alloy/", str(root) + "/")
            result = subprocess.run(
                ["bash"], input=script, text=True, capture_output=True,
                env={**os.environ, "PATH": str(bin_dir) + ":" + os.environ["PATH"],
                     "TEST_SECRET": secret, "TEST_AWS_STATUS": str(aws_status)},
            )
            self.assertNotIn(secret, result.stdout + result.stderr)
            self.assertEqual(list(root.glob(".grafana-token.*")), [])
            return result.returncode, target.read_text(), target.stat().st_mode & 0o777

    def test_plaintext_and_key_value_secrets(self):
        token = "glc_fake_test_token"
        for secret in (token, json.dumps({"GRAFANA_ALLOY_TOKEN": token}), json.dumps({"token": token})):
            with self.subTest(secret_format=secret[:1]):
                status, saved, mode = self.run_token_fetch(secret)
                self.assertEqual((status, saved, mode), (0, token, 0o640))

    def test_bad_secret_preserves_previous_token(self):
        for secret in ("invalid", '{"unexpected":"private"}', '{"token":123}', "glc_bad\nvalue"):
            status, saved, _ = self.run_token_fetch(secret)
            self.assertNotEqual(status, 0)
            self.assertEqual(saved, "glc_existing_test_token")

    def test_failed_aws_request_preserves_previous_token(self):
        status, saved, _ = self.run_token_fetch("glc_partial_test_token", aws_status=1)
        self.assertNotEqual(status, 0)
        self.assertEqual(saved, "glc_existing_test_token")


if __name__ == "__main__":
    unittest.main()
