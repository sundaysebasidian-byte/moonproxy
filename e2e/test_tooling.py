"""Local regressions for the development tools. Run: python3 e2e/test_tooling.py"""
from io import BytesIO
import importlib.util
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

import run as e2e

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("benchmark", ROOT / "bench/run.py")
bench = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bench)


class ToolTests(unittest.TestCase):
    def test_mistyped_check_does_not_generate(self):
        with tempfile.TemporaryDirectory() as tmp:
            pkg = Path(tmp) / "moon.pkg"
            pkg.write_text('import { "example/sdk" }\n')
            before = pkg.read_bytes()
            p = subprocess.run([sys.executable, str(ROOT / "scripts/gen_exports.py"),
                                "--chek", tmp], capture_output=True)
            self.assertNotEqual(p.returncode, 0)
            self.assertEqual(pkg.read_bytes(), before)
            self.assertFalse(pkg.with_name("exports.mbt").exists())

    def test_readme_quick_start_is_the_minimal_example(self):
        def code(text):  # without moonfmt's block markers and doc comments
            lines = [l for l in text.splitlines() if l.strip() and not l.startswith("///")]
            return "\n".join(lines)
        blocks = re.findall(r"```(\w+)\n(.*?)```", (ROOT / "README.md").read_text(), re.S)
        plugin, test = [body for lang, body in blocks if lang == "moonbit"]
        minimal = ROOT / "examples/minimal"
        self.assertEqual(code(plugin), code((minimal / "plugin.mbt").read_text()))
        self.assertIn(code(test), code((minimal / "plugin_test.mbt").read_text()))

    def test_check_can_be_placed_between_packages(self):
        subprocess.run(
            [sys.executable, str(ROOT / "scripts/gen_exports.py"),
             "examples/minimal", "--check", "examples/http_headers"],
            cwd=ROOT, capture_output=True, check=True,
        )

    def test_incomplete_benchmark_is_not_a_result(self):
        valid = "  50%  2ms\n  99%  5ms\n  100 requests in 1.00s\nRequests/sec: 100.0\n"
        def measure(out):
            with patch.object(bench.subprocess, "run", return_value=Mock(stdout=out)):
                return bench.wrk(10101)
        self.assertEqual(measure(valid), (100, {"50": "2ms", "99": "5ms"}, 0))
        for text in (valid.replace("100 requests", "0 requests"),
                     valid + "Socket errors: connect 0, read 0, write 0, timeout 1\n"):
            with self.assertRaises(ValueError):
                measure(text)

    def test_failed_start_and_container_ownership(self):
        process = Mock()
        process.poll.return_value = 125
        with tempfile.TemporaryDirectory() as tmp, patch.object(e2e.subprocess, "run") as docker:
            self.assertFalse(e2e.wait_ready(process))
            e2e.stop_container(tmp, process)
            docker.assert_not_called()
            Path(tmp, "cid").write_text("owned-id\n")
            e2e.stop_container(tmp, process)
            docker.assert_called_once_with(["docker", "stop", "-t", "2", "owned-id"],
                                          capture_output=True)

    def test_event_two_waits_for_first_consumer(self):
        handler = Mock()
        handler.wfile = BytesIO()
        gate = Mock()
        def after_first(timeout):
            self.assertIn(b"one", handler.wfile.getvalue())
            self.assertNotIn(b"two", handler.wfile.getvalue())
            return True
        gate.wait.side_effect = after_first
        e2e.backends.Echo._chunked(handler, "text/event-stream", ["one", "two"], 0, gate)
        gate.wait.assert_called_once()
        self.assertIn(b"two", handler.wfile.getvalue())

    def test_tcp_probe_accepts_fragmented_echo(self):
        # Limit the ordinary underlying socket reader to one byte per receive.
        class Fragmented(socket.socket):
            def recv_into(self, buf, nbytes=0, flags=0):
                return super().recv_into(buf, 1, flags)
            def recv(self, nbytes, flags=0):
                return super().recv(1, flags)
        pair, peer = socket.socketpair()
        with peer, Fragmented(fileno=pair.detach()) as stream:
            peer.sendall(b"ping")
            second = Mock()
            second.__enter__ = Mock(return_value=second)
            second.__exit__ = Mock(return_value=False)
            second.recv.return_value = b""
            with patch.object(e2e.socket, "create_connection", side_effect=[stream, second]), \
                 patch.object(e2e, "check") as check:
                e2e.test_tcp_quota()
                self.assertTrue(check.call_args_list[0].args[1])


if __name__ == "__main__":
    unittest.main()
