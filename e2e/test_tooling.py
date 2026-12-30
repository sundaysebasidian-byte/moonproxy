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

import plugin_images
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

    def generate(self, *args):
        return subprocess.run([sys.executable, str(ROOT / "scripts/gen_exports.py"),
                               *map(str, args)], capture_output=True, text=True)

    def test_callback_list_is_kept_and_can_be_reset(self):
        def exported():
            return set(re.findall(r'#export_name\("(\w+)"\)', (pkg / "exports.mbt").read_text()))
        with tempfile.TemporaryDirectory() as tmp:
            pkg = Path(tmp)
            (pkg / "moon.pkg").write_text('import { "example/sdk" }\n')
            self.assertEqual(self.generate(pkg).returncode, 0)
            everything = exported()
            self.assertEqual(len(everything), 27)
            self.assertEqual(self.generate("--callbacks", "on_log,on_request_headers", pkg).returncode, 0)
            some = {"proxy_abi_version_0_2_1", "proxy_on_memory_allocate", "proxy_on_context_create",
                    "proxy_on_vm_start", "proxy_on_configure", "proxy_on_delete",
                    "proxy_on_request_headers", "proxy_on_log"}
            self.assertEqual(exported(), some)
            self.assertEqual(self.generate(pkg).returncode, 0)
            self.assertEqual(exported(), some)
            self.assertEqual(self.generate("--check", pkg).returncode, 0)
            self.assertNotEqual(self.generate("--check", "--callbacks", "all", pkg).returncode, 0)
            self.assertEqual(self.generate("--callbacks", "all", pkg).returncode, 0)
            self.assertEqual(exported(), everything)

    def test_bad_callback_lists_are_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            pkg = Path(tmp)
            (pkg / "moon.pkg").write_text('import { "example/sdk" }\n')
            for args in (["--callbacks", "on_requst_headers", pkg], ["--callbacks", "", pkg],
                         ["--callbacks", "all,on_log", pkg], ["--callbacks", "on_log"]):
                p = self.generate(*args)
                self.assertNotEqual(p.returncode, 0, args)
                self.assertFalse((pkg / "exports.mbt").exists())

    def test_used_callback_missing_from_the_list_is_refused(self):
        cases = {
            "impl @moonproxy.HttpContext for S with fn on_request_body(_, _, _) {\n  Pause\n}": "on_request_body",
            "impl @moonproxy.HttpContext for S with on_log(_) {\n}": "on_log",
            "pub impl @moonproxy.TcpContext for\n  S with fn on_downstream_close(_, _) {\n}":
                "on_downstream_connection_close",
            "impl @moonproxy.RootContext for R with fn on_plugin_done(_) {\n  true\n}": "on_done",
            "fn f() -> Unit raise {\n  @moonproxy.dispatch_http_call()\n}": "on_http_call_response",
            "fn f() -> Unit raise {\n  @moonproxy.open_grpc_stream()\n}": "on_grpc_close",
        }
        for code, name in cases.items():
            with self.subTest(name), tempfile.TemporaryDirectory() as tmp:
                pkg = Path(tmp)
                (pkg / "moon.pkg").write_text('import { "example/sdk" }\n')
                self.assertEqual(self.generate("--callbacks", "on_request_headers", pkg).returncode, 0)
                # Implemented later: the saved list no longer covers the plugin.
                (pkg / "plugin.mbt").write_text(f"///|\n{code}\n")
                for args in ([pkg], ["--check", pkg]):
                    p = self.generate(*args)
                    self.assertNotEqual(p.returncode, 0)
                    self.assertIn(name, p.stderr)
                self.assertEqual(self.generate("--callbacks", "all", pkg).returncode, 0)
        with tempfile.TemporaryDirectory() as tmp:
            pkg = Path(tmp)
            (pkg / "moon.pkg").write_text('import { "example/sdk" }\n')
            for name in ("plugin_test.mbt", "plugin_wbtest.mbt"):
                (pkg / name).write_text(next(iter(cases)))
            (pkg / "plugin.mbt").write_text("// impl HttpContext for S with fn on_log\n")
            self.assertEqual(self.generate("--callbacks", "on_request_headers", pkg).returncode, 0)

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

    def test_image_pull_is_retried_and_gives_up(self):
        ok, bad = Mock(returncode=0), Mock(returncode=1, stderr="timeout")
        with patch.object(plugin_images.time, "sleep"), patch("sys.stderr"):
            with patch.object(plugin_images.subprocess, "run", side_effect=[bad, bad, ok]) as run:
                plugin_images.pull("some/image")
                self.assertEqual(run.call_count, 3)
            with patch.object(plugin_images.subprocess, "run", return_value=bad) as run:
                with self.assertRaisesRegex(RuntimeError, "some/image"):
                    plugin_images.pull("some/image", attempts=2)
                self.assertEqual(run.call_count, 2)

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
