#!/usr/bin/env python3
"""End-to-end test: the example plugins, compiled by moon to wasm, running
inside a real Envoy (docker, 4 worker threads) against loopback backends.

Usage: python3 e2e/run.py <dir with <plugin>.wasm files> [--image IMAGE]
Needs docker and the Python package `grpcio` (for the gRPC backend).
"""
import argparse
import concurrent.futures
import http.client
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import zlib

sys.path.insert(0, os.path.dirname(__file__))
import backends  # noqa: E402
import envoy_config as ec  # noqa: E402

IMAGE = "envoyproxy/envoy:v1.34.1"

PLUGINS = {
    # name: (port, config)
    "http_headers": (10001, {"header": "x-powered-by", "value": "moonproxy-e2e"}),
    "api_key_auth": (10002, {"header": "x-api-key", "keys": {"k-1": "alice"}}),
    "rate_limit": (10003, {"rate_per_second": 1, "burst": 5, "key_header": "x-client"}),
    "pii_mask": (10004, {}),
    "ext_authz": (10005, {"cluster": "authz", "authority": "authz", "path": "/check",
                          "timeout_ms": 1000, "forward": ["authorization"],
                          "copy_back": ["x-user-id"]}),
    "ai_guard": (10006, {"allowed_models": ["gpt-4o-mini"], "deny_words": ["internal-only"],
                         "max_tokens": 256}),
    "minimal": (10008, {}),
    "grpc_health": (10010, {"cluster": "health", "service": "shop", "retry_ms": 200}),
    "deflate": (10011, {}),
}
TCP_PORT = 10007
# A second ext_authz instance whose auth cluster is down, with fail_open.
AUTHZ_OPEN_PORT = 10009

# Where the proxy listens. istio.py and higress.py run the same tests against
# their gateways and set this, the ports above and `stats`.
HOST = "127.0.0.1"
HEALTH = backends.Health()
RESULTS = []


def check(name, cond, detail=""):
    RESULTS.append((name, bool(cond), detail))
    print(("PASS " if cond else "FAIL ") + name + (f"  [{detail}]" if detail and not cond else ""))


def request(port, path, method="GET", headers=None, body=None):
    req = urllib.request.Request(f"http://{HOST}:{port}{path}", data=body,
                                 method=method, headers=headers or {})
    try:
        with urllib.request.urlopen(req, timeout=5) as r:
            return r.status, dict((k.lower(), v) for k, v in r.headers.items()), r.read()
    except urllib.error.HTTPError as e:
        return e.code, dict((k.lower(), v) for k, v in e.headers.items()), e.read()


def stop_container(work, process):
    # Docker writes the ID only when it has created our container. Never stop
    # another invocation's container if this invocation failed at startup.
    cid = Path(work, "cid")
    if cid.exists() and (container := cid.read_text().strip()):
        subprocess.run(["docker", "stop", "-t", "2", container], capture_output=True)
    process.wait(timeout=30)


def wait_ready(process, timeout=60):
    deadline = time.monotonic() + timeout
    while process.poll() is None and time.monotonic() < deadline:
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{ec.ADMIN_PORT}/ready", timeout=1) as r:
                if r.read().strip() == b"LIVE":
                    return True
        except OSError:
            pass
        time.sleep(0.5)
    return False


def stats():
    with urllib.request.urlopen(f"http://127.0.0.1:{ec.ADMIN_PORT}/stats?filter=wasmcustom", timeout=5) as r:
        out = {}
        for line in r.read().decode().splitlines():
            k, _, v = line.partition(": ")
            out[k.strip()] = v.strip()
        return out


def test_http_headers(read_log):
    port = PLUGINS["http_headers"][0]
    status, headers, body = request(port, "/hello")
    check("http_headers: request passes", status == 200 and body == b"hello", status)
    check("http_headers: response header set", headers.get("x-powered-by") == "moonproxy-e2e", headers)


    target = "/header-log-fixture?cursor=sample-page"
    status, _, body = request(port, target)
    check("http_headers: upstream receives original query", status == 200 and json.loads(body)["path"] == target, status)
    # Match only this request's plugin log, not unrelated Envoy diagnostics.
    for _ in range(20):
        lines = [line for line in read_log().splitlines()
                 if "GET /header-log-fixture" in line]
        if lines:
            break
        time.sleep(0.05)
    check("http_headers: plugin logs path without query",
          bool(lines) and all(line.rstrip().endswith("GET /header-log-fixture") for line in lines), lines)


def test_api_key_auth():
    port = PLUGINS["api_key_auth"][0]
    status, headers, _ = request(port, "/x")
    check("api_key_auth: missing key is 401", status == 401 and "www-authenticate" in headers, status)
    status, _, _ = request(port, "/x", headers={"x-api-key": "nope"})
    check("api_key_auth: unknown key is 403", status == 403, status)
    status, _, body = request(port, "/x", headers={"x-api-key": "k-1", "x-consumer": "forged"})
    seen = json.loads(body)["headers"] if status == 200 else {}
    check("api_key_auth: key stripped before upstream", status == 200 and "x-api-key" not in seen, seen)
    check("api_key_auth: consumer header replaced", seen.get("x-consumer") == "alice", seen)


def test_rate_limit():
    port = PLUGINS["rate_limit"][0]

    def one(_):
        return request(port, "/r", headers={"x-client": "c1"})[0]

    # The first write of a bucket cannot be a compare-and-swap (proxy-wasm
    # CAS 0 always wins), so create it with one request first. After that
    # every update is a CAS and the burst of 5 must hold exactly.
    first = one(0)
    # 39 concurrent requests spread over Envoy's 4 workers, one shared bucket.
    with concurrent.futures.ThreadPoolExecutor(max_workers=20) as pool:
        codes = [first] + list(pool.map(one, range(39)))
    ok = codes.count(200)
    limited = codes.count(429)
    # One token may refill (1/s) while the batch runs.
    check("rate_limit: burst of 5 shared by all workers", 5 <= ok <= 6 and ok + limited == 40,
          f"200 x{ok}, 429 x{limited}")
    retry = [request(port, "/r", headers={"x-client": "c1"})[1] for _ in range(3)]
    check("rate_limit: 429 carries retry-after", any("retry-after" in h for h in retry), retry)
    status, _, _ = request(port, "/r", headers={"x-client": "other"})
    check("rate_limit: other clients unaffected", status == 200, status)


def test_pii_mask():
    port = PLUGINS["pii_mask"][0]
    status, _, body = request(port, "/pii")
    check("pii_mask: chunked response masked",
          status == 200 and body == b'{"user":"a****@example.com","tel":"138****5678"}', body)
    status, _, body = request(port, "/x", headers={"accept-encoding": "gzip", "range": "bytes=0-9"})
    seen = json.loads(body)["headers"] if status == 200 else {}
    check("pii_mask: upstream never asked for compression or a byte range",
          status == 200 and "accept-encoding" not in seen and "range" not in seen, seen)
    status, _, body = request(port, "/pii-untyped")
    check("pii_mask: body without content-type masked", body == b'{"tel":"138****5678"}', (status, body))
    # Server-sent events: the first event must arrive (masked) while the
    # backend is waiting for our acknowledgement, before the stream can end.
    conn = http.client.HTTPConnection(HOST, port, timeout=5)
    backends.SSE_CONTINUE.clear()
    try:
        conn.request("GET", "/sse")
        resp = conn.getresponse()
        first = resp.readline()
        # The upstream cannot send the second event until this read succeeds.
        backends.SSE_CONTINUE.set()
        rest = resp.read()
    finally:
        backends.SSE_CONTINUE.set()
        conn.close()
    check("pii_mask: server-sent events stream masked, event by event",
          first == b"data: 138****5678\n" and first + rest == b"data: 138****5678\n\ndata: 139****5678\n\n",
          (first, rest))


def test_ext_authz():
    port = PLUGINS["ext_authz"][0]
    status, _, body = request(port, "/orders", headers={"authorization": "Bearer good",
                                                        "x-user-id": "forged"})
    seen = json.loads(body)["headers"] if status == 200 else {}
    check("ext_authz: allowed request gets identity", status == 200 and seen.get("x-user-id") == "u-1",
          (status, seen))
    status, _, body = request(port, "/orders", headers={"authorization": "Bearer bad"})
    check("ext_authz: denial passed through", status == 403 and b"bad token" in body, (status, body))


def seen_by_backend():
    with urllib.request.urlopen("http://127.0.0.1:8081/__seen", timeout=5) as r:
        return [tuple(x) for x in json.loads(r.read())]


def test_ext_authz_body():
    port = PLUGINS["ext_authz"][0]
    payload = json.dumps({"amount": 100}).encode()
    status, _, _ = request(port, "/transfer-denied", "POST",
                           {"authorization": "Bearer bad", "content-type": "application/json"}, payload)
    time.sleep(0.3)
    reached = ("POST", "/transfer-denied") in seen_by_backend()
    check("ext_authz: denied POST body never reaches the upstream", status == 403 and not reached,
          (status, reached))
    status, _, body = request(port, "/transfer-ok", "POST",
                              {"authorization": "Bearer good", "content-type": "application/json"}, payload)
    seen = json.loads(body) if status == 200 else {}
    check("ext_authz: allowed POST body forwarded intact", seen.get("body") == payload.decode(), seen)


def test_ext_authz_fail_open():
    status, _, body = request(AUTHZ_OPEN_PORT, "/open", headers={"x-user-id": "forged"})
    seen = json.loads(body)["headers"] if status == 200 else {}
    check("ext_authz: fail open passes the request", status == 200, status)
    check("ext_authz: fail open strips forged identity", "x-user-id" not in seen, seen)


def test_minimal():
    port = PLUGINS["minimal"][0]
    status, _, _ = request(port, "/m")
    check("minimal (README example): no key is 401", status == 401, status)
    status, _, body = request(port, "/m", headers={"x-api-key": "k"})
    seen = json.loads(body)["headers"] if status == 200 else {}
    check("minimal (README example): request marked", seen.get("x-checked-by") == "moonbit", seen)


def test_ai_guard():
    port = PLUGINS["ai_guard"][0]
    hdrs = {"content-type": "application/json"}
    req = {"model": "gpt-4o-mini", "max_tokens": 4000,
           "messages": [{"role": "user", "content": "hi"}]}
    status, _, body = request(port, "/v1/chat/completions", "POST", hdrs, json.dumps(req).encode())
    seen = json.loads(body) if status == 200 else {}
    fwd = json.loads(seen.get("body") or "{}")
    check("ai_guard: max_tokens capped upstream", fwd.get("max_tokens") == 256, seen)
    check("ai_guard: rewritten body arrives whole",
          seen.get("body_bytes") == len((seen.get("body") or "").encode()) and fwd.get("model") == "gpt-4o-mini",
          seen)
    req["model"] = "gpt-5"
    status, _, body = request(port, "/v1/chat/completions", "POST", hdrs, json.dumps(req).encode())
    check("ai_guard: disallowed model is 400", status == 400 and b"policy_violation" in body, (status, body))
    # Path tricks and other LLM endpoints must not skip the check.
    for path in ("/v1/Chat//complet%69ons/", "/v1/chat/completions/x/..", "/v1/chat/completions/.",
                 "/v1/responses"):
        status, _, body = request(port, path, "POST", hdrs, json.dumps(req).encode())
        check(f"ai_guard: {path} is checked", status == 400 and b"policy_violation" in body, (status, body))


def eventually(cond, timeout=10):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if cond():
            return True
        time.sleep(0.05)
    return False


def listening(port):
    try:
        socket.create_connection((HOST, port), timeout=2).close()
        return True
    except OSError:
        return False


def test_grpc_health():
    port = PLUGINS["grpc_health"][0]

    # Every one of the 4 workers watches on its own, and which worker takes a
    # new connection is up to the kernel: ask over many connections.
    def all_answer(want):
        with concurrent.futures.ThreadPoolExecutor(max_workers=16) as pool:
            return set(pool.map(lambda _: request(port, "/g")[0], range(48))) == {want}

    check("grpc_health: Watch reports SERVING, traffic flows", eventually(lambda: all_answer(200)))
    HEALTH.set("NOT_SERVING")
    check("grpc_health: a status pushed on the open stream turns traffic away",
          eventually(lambda: all_answer(503)))
    status, _, body = request(port, "/healthz")
    check("grpc_health: unary Check sees NOT_SERVING",
          status == 503 and json.loads(body) == {"status": "NOT_SERVING"}, (status, body))
    HEALTH.set("SERVING")
    check("grpc_health: traffic comes back", eventually(lambda: all_answer(200)))
    status, _, body = request(port, "/healthz")
    check("grpc_health: unary Check sees SERVING",
          status == 200 and json.loads(body) == {"status": "SERVING"}, (status, body))
    before = HEALTH.watches
    HEALTH.drop_watches()
    check("grpc_health: streams the server aborted are opened again",
          eventually(lambda: HEALTH.watches >= before + 4) and eventually(lambda: all_answer(200)),
          (before, HEALTH.watches))
    # Last: with the server gone the call must fail cleanly, not hang.
    HEALTH.server.stop(None).wait()
    status, _, body = request(port, "/healthz")
    check("grpc_health: unreachable backend is a 502 with the gRPC status",
          status == 502 and json.loads(body).get("grpc_status") == 14, (status, body))


def test_deflate():
    port = PLUGINS["deflate"][0]
    status, headers, body = request(port, "/hello", headers={"accept-encoding": "deflate"})
    check("deflate: body compressed by Envoy's foreign function",
          status == 200 and headers.get("content-encoding") == "deflate" and
          zlib.decompress(body) == b"hello", (status, headers, body))
    status, headers, body = request(port, "/hello", headers={"accept-encoding": "identity"})
    check("deflate: other clients get the original",
          status == 200 and "content-encoding" not in headers and body == b"hello", (headers, body))
    status, headers, body = request(port, "/pii", headers={"accept-encoding": "deflate"})
    check("deflate: chunked body compressed as one",
          zlib.decompress(body) == b'{"user":"alice@example.com","tel":"13812345678"}', body)


def test_tcp_quota():
    with socket.create_connection((HOST, TCP_PORT), timeout=5) as s:
        s.sendall(b"ping")
        with s.makefile("rb") as stream:
            check("tcp_quota: data relayed", stream.read(4) == b"ping")
    with socket.create_connection((HOST, TCP_PORT), timeout=5) as s:
        closed = False
        try:
            for _ in range(10):
                s.sendall(b"x" * 64)
                if s.recv(4096) == b"":
                    closed = True
                    break
        except socket.timeout:
            closed = False  # still open, just silent: that is a failure
        except OSError:
            closed = True  # reset by the proxy
        check("tcp_quota: connection over quota closed", closed)


METRICS = {"api_key_auth": "allowed", "rate_limit": "limited", "pii_mask": "masked_responses",
           "ext_authz": "denied", "ai_guard": "allowed", "tcp_quota": "closed"}


def test_metrics():
    st = stats()
    want = [f"wasmcustom.{plugin}.{metric}" for plugin, metric in METRICS.items()]
    missing = [k for k in want if int(st.get(k, "0") or 0) < 1]
    check("metrics: plugin counters exported through Envoy stats", not missing, missing)


def run_tests(tests):
    for t in tests:
        try:
            t()
        except Exception as e:  # report and continue with the other plugins
            check(getattr(t, "__name__", "test"), False, repr(e))


def finish(title, read_log):
    """Print the outcome, exit with status 1 if anything failed."""
    failed = [r for r in RESULTS if not r[1]]
    print(f"\n{len(RESULTS) - len(failed)}/{len(RESULTS)} checks passed")
    if failed:
        print("---- proxy log (tail) ----")
        print("\n".join(read_log().splitlines()[-80:]))
        sys.exit(1)
    summary = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary:
        with open(summary, "a") as f:
            f.write(f"### {title}\n\n| check | result |\n|---|---|\n")
            for name, _, _ in RESULTS:
                f.write(f"| {name} | pass |\n")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("wasm_dir")
    ap.add_argument("--image", default=IMAGE)
    args = ap.parse_args()
    wasm_dir = os.path.abspath(args.wasm_dir)
    listeners = [ec.http_listener(n, port, f"/plugins/{n}.wasm", cfg) for n, (port, cfg) in PLUGINS.items()]
    listeners.append(ec.tcp_listener("tcp_quota", TCP_PORT, "/plugins/tcp_quota.wasm", {"max_bytes": 256}))
    listeners.append(ec.http_listener("ext_authz_open", AUTHZ_OPEN_PORT, "/plugins/ext_authz.wasm",
                                      {"cluster": "authz_down", "authority": "authz", "timeout_ms": 500,
                                       "copy_back": ["x-user-id"], "fail_open": True}))
    backends.start()
    HEALTH.start()
    work = tempfile.mkdtemp()
    os.chmod(work, 0o755)  # Envoy runs as an unprivileged user in the image
    with open(os.path.join(work, "envoy.json"), "w") as f:
        json.dump(ec.bootstrap(listeners), f, indent=1)
    log = open(os.path.join(work, "envoy.log"), "w")

    def read_log():
        return Path(work, "envoy.log").read_text(errors="replace")

    cmd = ["docker", "run", "--rm", "--cidfile", os.path.join(work, "cid"), "--network", "host",
           "-v", f"{wasm_dir}:/plugins:ro", "-v", f"{work}:/cfg:ro", args.image,
           "envoy", "-c", "/cfg/envoy.json", "--concurrency", "4",
           "--component-log-level", "wasm:info"]
    envoy = subprocess.Popen(cmd, stdout=log, stderr=subprocess.STDOUT)
    try:
        if not wait_ready(envoy):
            check("envoy started with all plugins loaded", False)
        else:
            check("envoy started with all plugins loaded", True)
            run_tests([lambda: test_http_headers(read_log), test_api_key_auth, test_rate_limit,
                       test_pii_mask, test_ext_authz, test_ext_authz_body, test_ext_authz_fail_open,
                       test_ai_guard, test_tcp_quota, test_minimal, test_deflate, test_grpc_health,
                       test_metrics])
    finally:
        stop_container(work, envoy)
        HEALTH.server.stop(None)
        log.close()
    finish("Envoy end-to-end", read_log)


if __name__ == "__main__":
    main()
