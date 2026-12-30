#!/usr/bin/env python3
"""End-to-end test in Higress: the example plugins loaded one after another
with WasmPlugin resources into the all-in-one image (controller, pilot and
gateway), and the checks of run.py sent through the gateway.

Usage: python3 e2e/higress.py <dir with <plugin>.wasm files> [--version 2.2.8]
Needs Linux, docker and the Python package `grpcio`.

The image keeps its resources as files under /data and picks up changes, so
the test writes them there.

Higress attaches a WasmPlugin to every route of the gateway, hence one at a
time. api_key_auth also runs with `matchRules`, which narrow that down. There
are no network (TCP) plugins, so tcp_quota is left out.
"""
import argparse
import json
import re
import subprocess
import tempfile
import time
import urllib.request
from pathlib import Path

import run as e2e
import plugin_images

IMAGE = "higress-registry.cn-hangzhou.cr.aliyuncs.com/higress/all-in-one"
CONTAINER = "moonproxy-higress"
NAMESPACE = "higress-system"
PORT = 8080
ADMIN = "http://127.0.0.1:15000"
BACKENDS = {"echo": (8081, "http"), "authz": (8082, "http"), "health": (8084, "grpc"),
            "authz-down": (8089, "http")}


def sh(*args):
    p = subprocess.run(args, capture_output=True, text=True)
    if p.returncode:
        raise RuntimeError(f"{' '.join(args)}: {p.stderr.strip()}")
    return p.stdout


def admin(path):
    with urllib.request.urlopen(ADMIN + path, timeout=5) as r:
        return r.read().decode()


def stats():
    lines = (line.partition(": ") for line in admin("/stats?filter=wasmcustom").splitlines())
    return {name.strip(): value.strip() for name, _, value in lines}


def read_log(program="gateway"):
    # Istio's log format appends the thread to every line.
    out = subprocess.run(["docker", "exec", CONTAINER, "cat", f"/var/log/higress/{program}.log"],
                         capture_output=True, text=True, errors="replace")
    return re.sub(r"\tthread=\d+$", "", out.stdout + out.stderr, flags=re.M)


def envoy_cluster(backend):
    """The name Higress gives the Envoy cluster of a service source."""
    return f"outbound|80||{backend}.static"


def quietly(f, *args):
    try:
        return f(*args)
    except OSError:
        return None


def require(name, cond):
    """Record a check that everything after it depends on."""
    e2e.check(name, cond)
    if not cond:
        for program in ("apiserver", "controller", "pilot"):
            print(f"---- {program} log (tail) ----")
            print("\n".join(read_log(program).splitlines()[-40:]))
        raise RuntimeError(name)


def resource(kind, api, name, spec, **annotations):
    return {"apiVersion": api, "kind": kind, "spec": spec,
            "metadata": {"name": name, "namespace": NAMESPACE, "annotations": annotations}}


def routing():
    yield resource("McpBridge", "networking.higress.io/v1", "default", {"registries": [
        {"name": name, "type": "static", "domain": f"127.0.0.1:{port}", "port": 80, "protocol": protocol}
        for name, (port, protocol) in BACKENDS.items()]})
    # The gateway only learns the clusters that some route leads to, so the
    # ones plugins call get a route as well, on a host of their own.
    for name in BACKENDS:
        rule = {"http": {"paths": [{"path": "/", "pathType": "Prefix", "backend": {"resource": {
            "apiGroup": "networking.higress.io", "kind": "McpBridge", "name": "default"}}}]}}
        if name != "echo":
            rule["host"] = f"{name}.internal"
        yield resource("Ingress", "networking.k8s.io/v1", name, {"ingressClassName": "higress", "rules": [rule]},
                       **{"higress.io/destination": f"{name}.static:80"})


def keys(name):
    return {"keys": {f"k-{name}": name}}


MATCH_RULES = [
    {"ingress": ["authz"], "config": keys("ingress")},
    {"domain": ["*.rules.test"], "config": keys("domain")},
    {"service": ["health.static:80"], "config": keys("service")},
]


def test_match_rules(default):
    """Each rule accepts its own key and no other; `default` is the key for
    requests no rule matches, None if they need none."""
    def verdict(host, key):
        headers = {"host": host, **({"x-api-key": key} if key else {})}
        body = e2e.request(PORT, "/x", headers=headers)[2]
        # Some backends answer 403 themselves, so go by the plugin's message.
        return next((m for m in ("missing api key", "invalid api key") if m.encode() in body), "passed")

    def test():
        hosts = {"authz.internal": "k-ingress", "a.rules.test": "k-domain", "A.Rules.Test:8080": "k-domain",
                 "health.internal": "k-service", "rules.test": default}
        for host, own in hosts.items():
            for key in (None, "k-ingress", "k-domain", "k-service", "k-default"):
                want = "passed" if own in (None, key) else "invalid api key" if key else "missing api key"
                got = verdict(host, key)
                e2e.check(f"matchRules, default key {default}: {host} with key {key}: {want}", got == want, got)
    return test


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("wasm_dir")
    ap.add_argument("--version", default="2.2.8")
    args = ap.parse_args()
    data = Path(tempfile.mkdtemp())

    def path(kind, name):
        return data / f"{kind.lower()}{'es' if kind == 'Ingress' else 's'}" / f"{name}.yaml"

    def put(item):
        file = path(item["kind"], item["metadata"]["name"])
        file.parent.mkdir(exist_ok=True)
        file.write_text(json.dumps(item))  # JSON is YAML

    def with_plugin(name, wasm, config, *tests, rules=None):
        """Load the plugin, run the tests, remove it again. Without `config`
        it only applies where one of the `matchRules` does."""
        name = name.replace("_", "-")

        def loaded():
            # A listener goes from warming to active once its plugins started.
            dump = json.loads(admin("/config_dump?resource=dynamic_listeners"))
            active = [listener.get("active_state") for listener in dump.get("configs", [])]
            return f"{NAMESPACE}.{name}" in json.dumps(active)

        spec = {"url": f"oci://localhost:{plugin_images.PORT}/{wasm}:e2e", "failStrategy": "FAIL_CLOSE",
                **({"defaultConfigDisable": True} if config is None else {"defaultConfig": config}),
                **({"matchRules": rules} if rules else {})}
        put(resource("WasmPlugin", "extensions.higress.io/v1alpha1", name, spec))
        require(f"{name}: loaded from the registry by Higress", e2e.eventually(loaded, 60))
        time.sleep(1)  # until every worker has switched to that listener
        e2e.run_tests(tests)
        path("WasmPlugin", name).unlink()
        require(f"{name}: removed", e2e.eventually(lambda: not loaded(), 60))

    def counted(name):
        def test():
            key = f"wasmcustom.{name}.{e2e.METRICS[name]}"
            e2e.check(f"metrics: {key} exported", int(stats().get(key) or 0) >= 1, stats())
        return test

    e2e.PLUGINS = {name: (PORT, config) for name, (_, config) in e2e.PLUGINS.items()}
    e2e.AUTHZ_OPEN_PORT = PORT
    e2e.backends.start()
    e2e.HEALTH.start()
    plugin_images.publish(args.wasm_dir)
    for item in routing():
        put(item)
    path("WasmPlugin", "").parent.mkdir()  # before the container creates it as root
    subprocess.run(["docker", "rm", "-f", CONTAINER], capture_output=True)
    plugin_images.pull(f"{IMAGE}:{args.version}")
    sh("docker", "run", "-d", "--name", CONTAINER, "--network", "host", "-v", f"{data}:/data",
       "-e", "MODE=gateway",
       "-e", "GATEWAY_CONCURRENCY=4", "-e", "GATEWAY_COMPONENT_LOG_LEVEL=wasm:info", f"{IMAGE}:{args.version}")
    try:
        require("Higress started", e2e.eventually(lambda: quietly(admin, "/ready"), 120))
        require("route to the backend", e2e.eventually(
            lambda: (quietly(e2e.request, PORT, "/hello") or [0])[0] == 200, 60))
        tests = {
            "http_headers": [lambda: e2e.test_http_headers(read_log)],
            "api_key_auth": [e2e.test_api_key_auth],
            "rate_limit": [e2e.test_rate_limit],
            "pii_mask": [e2e.test_pii_mask],
            "ext_authz": [e2e.test_ext_authz, e2e.test_ext_authz_body],
            "ai_guard": [e2e.test_ai_guard],
            "minimal": [e2e.test_minimal],
            "deflate": [e2e.test_deflate],
            "grpc_health": [e2e.test_grpc_health],  # last: it stops its backend
        }
        with_plugin("ext_authz_open", "ext_authz",
                    {"cluster": envoy_cluster("authz-down"), "authority": "authz", "timeout_ms": 500,
                     "copy_back": ["x-user-id"], "fail_open": True}, e2e.test_ext_authz_fail_open)
        with_plugin("rules_with_default", "api_key_auth", keys("default"),
                    test_match_rules("k-default"), rules=MATCH_RULES)
        with_plugin("rules_only", "api_key_auth", None, test_match_rules(None), rules=MATCH_RULES)
        for name, checks in tests.items():
            config = e2e.PLUGINS[name][1]
            if "cluster" in config:
                config = {**config, "cluster": envoy_cluster(config["cluster"])}
            if name in e2e.METRICS:
                checks.append(counted(name))
            with_plugin(name, name, config, *checks)
    except RuntimeError as e:
        e2e.check("Higress test completed", False, e)
    finally:
        log = read_log()
        subprocess.run(["docker", "rm", "-f", CONTAINER], capture_output=True)
        e2e.HEALTH.server.stop(None)
        plugin_images.stop()
    e2e.finish("Higress end-to-end", lambda: log)


if __name__ == "__main__":
    main()
