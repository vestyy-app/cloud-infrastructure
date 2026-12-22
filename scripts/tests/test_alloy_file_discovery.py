"""Optional real-binary regression: ALLOY_BINARY=/path/to/alloy python -m unittest ..."""
import datetime
import http.server
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request


ROOT = Path(__file__).resolve().parents[2]
ALLOY_BINARY = os.environ.get("ALLOY_BINARY")


@unittest.skipUnless(ALLOY_BINARY, "Set ALLOY_BINARY to run local Alloy integration checks")
class AlloyFileDiscoveryTest(unittest.TestCase):
    def test_discovers_application_log_created_after_startup(self):
        delivered = threading.Event()

        class LokiSink(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                self.rfile.read(int(self.headers.get("Content-Length", "0")))
                self.send_response(204)
                self.end_headers()
                delivered.set()

            def log_message(self, *_args):
                pass

        sink = http.server.ThreadingHTTPServer(("127.0.0.1", 0), LokiSink)
        threading.Thread(target=sink.serve_forever, daemon=True).start()
        with socket.socket() as reservation:
            reservation.bind(("127.0.0.1", 0))
            alloy_port = reservation.getsockname()[1]
        try:
            with tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                app_log = root / "late-app.log"
                template = (ROOT / "modules/backend/templates/config.alloy.tpl").read_text()
                pipeline = 'discovery.relabel "backend_logs" {' + template.split(
                    'discovery.relabel "backend_logs" {', 1
                )[1].split('loki.source.file "bootstrap" {', 1)[0]
                pipeline = pipeline.replace("/var/log/backend/app.log", str(app_log))
                pipeline += 'loki.write "grafana_cloud_loki" {\n endpoint {\n url = "http://127.0.0.1:%d/loki/api/v1/push"\n }\n}\n' % sink.server_port
                config = root / "config.alloy"
                config.write_text(pipeline)
                with (root / "alloy.log").open("w+") as log:
                    process = subprocess.Popen([
                        ALLOY_BINARY, "run", "--disable-reporting",
                        "--server.http.listen-addr=127.0.0.1:%d" % alloy_port,
                        "--storage.path=" + str(root / "state"), str(config),
                    ], stdout=log, stderr=subprocess.STDOUT)
                    try:
                        deadline = time.monotonic() + 10
                        while time.monotonic() < deadline:
                            if process.poll() is not None:
                                log.seek(0)
                                self.fail("Alloy exited: " + log.read())
                            try:
                                with urllib.request.urlopen(
                                    "http://127.0.0.1:%d/-/ready" % alloy_port, timeout=1
                                ):
                                    break
                            except (OSError, urllib.error.URLError):
                                time.sleep(0.1)
                        else:
                            self.fail("Alloy did not become ready")
                        self.assertFalse(app_log.exists())
                        timestamp = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds")
                        app_log.write_text(timestamp + " INFO late application startup\n\tat regression.Test.run(Test.java:1)\n")
                        self.assertTrue(delivered.wait(25), "File created after Alloy startup was not delivered to Loki")
                        with urllib.request.urlopen("http://127.0.0.1:%d/metrics" % alloy_port, timeout=2) as response:
                            metrics = response.read().decode()
                        lines = [line for line in metrics.splitlines() if line.startswith("loki_source_file_read_lines_total{")]
                        self.assertTrue(any(float(line.rsplit(" ", 1)[1]) >= 2 for line in lines))
                    finally:
                        process.terminate()
                        try:
                            process.wait(timeout=5)
                        except subprocess.TimeoutExpired:
                            process.kill()
                            process.wait()
        finally:
            sink.shutdown()
            sink.server_close()


if __name__ == "__main__":
    unittest.main()
