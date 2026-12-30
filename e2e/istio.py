#!/usr/bin/env python3
"""End-to-end test in Istio: every example plugin attached to the ingress
gateway of a kind cluster with TrafficExtension and WasmPlugin resources, and
the checks of run.py sent through it.

Usage: python3 e2e/istio.py <dir with <plugin>.wasm files>
Needs Linux, docker, the Python package `grpcio`, and a kind cluster named
"kind" that is the current kubectl context, with Istio's ingress gateway:

  kind create cluster
  istioctl install -y --set meshConfig.defaultConfig.concurrency=4
"""
import json
import re
import subprocess
import sys

import run as e2e
import plugin_images

NAMESPACE = "istio-system"
GATEWAY = {"istio": "ingressgateway"}
BACKENDS = {"echo": (8081, "HTTP"), "authz": (8082, "HTTP"), "tcp-echo": (8083, "TCP"),
            "health": (8084, "GRPC"), "authz-down": (8089, "HTTP")}


def sh(*args, stdin=None):
    p = subprocess.run(args, input=stdin, capture_output=True, text=True)
    if p.returncode:
        raise RuntimeError(f"{' '.join(args)}: {p.stderr.strip()}")
    return p.stdout


def kubectl(*args, stdin=None):
    return sh("kubectl", "-n", NAMESPACE, *args, stdin=stdin)


def envoy_cluster(backend):
    """The name Istio gives the Envoy cluster of a service."""
    return f"outbound|{BACKENDS[backend][0]}||{backend}.test"


def resource(kind, api, name, spec):
    return {"apiVersion": api, "kind": kind,
            "metadata": {"name": name, "namespace": NAMESPACE}, "spec": spec}


def plugin(kind, name, image, port, config, type_="HTTP"):
    wasm = {"url": image, "type": type_, "failStrategy": "FAIL_CLOSE"}
    if config:
        wasm["pluginConfig"] = config
    spec = {"selector": {"matchLabels": GATEWAY}, "match": [{"ports": [{"number": port}]}]}
    spec.update({"wasm": wasm} if kind == "TrafficExtension" else wasm)
    return resource(kind, "extensions.istio.io/v1alpha1", name.replace("_", "-"), spec)


def resources(host):
    """`host` is the address under which the cluster reaches this machine."""
    networking = "networking.istio.io/v1"
    for name, (port, protocol) in BACKENDS.items():
        yield resource("ServiceEntry", networking, name, {
            "hosts": [f"{name}.test"], "location": "MESH_EXTERNAL", "resolution": "STATIC",
            "ports": [{"number": port, "name": protocol.lower(), "protocol": protocol}],
            "endpoints": [{"address": host}]})
    http_ports = [port for port, _ in e2e.PLUGINS.values()] + [e2e.AUTHZ_OPEN_PORT]
    yield resource("Gateway", networking, "plugins", {
        "selector": GATEWAY,
        "servers": [{"port": {"number": p, "name": f"http-{p}", "protocol": "HTTP"}, "hosts": ["*"]}
                    for p in http_ports] +
                   [{"port": {"number": e2e.TCP_PORT, "name": "tcp", "protocol": "TCP"}, "hosts": ["*"]}]})
    yield resource("VirtualService", networking, "plugins", {
        "hosts": ["*"], "gateways": ["plugins"],
        "http": [{"route": [{"destination": {"host": "echo.test", "port": {"number": 8081}}}]}],
        "tcp": [{"match": [{"port": e2e.TCP_PORT}],
                 "route": [{"destination": {"host": "tcp-echo.test", "port": {"number": 8083}}}]}]})

    def image(name):
        return f"oci://{host}:{plugin_images.PORT}/{name}:e2e"

    for name, (port, config) in e2e.PLUGINS.items():
        if "cluster" in config:
            config = {**config, "cluster": envoy_cluster(config["cluster"])}
        # Istio 1.30 introduced TrafficExtension as the successor of
        # WasmPlugin; one plugin keeps using the older resource.
        kind = "WasmPlugin" if name == "minimal" else "TrafficExtension"
        yield plugin(kind, name, image(name), port, config)
    yield plugin("TrafficExtension", "ext_authz_open", image("ext_authz"), e2e.AUTHZ_OPEN_PORT,
                 {"cluster": envoy_cluster("authz-down"), "authority": "authz", "timeout_ms": 500,
                  "copy_back": ["x-user-id"], "fail_open": True})
    yield plugin("TrafficExtension", "tcp_quota", image("tcp_quota"), e2e.TCP_PORT,
                 {"max_bytes": 256}, "NETWORK")


def main():
    wasm_dir = sys.argv[1]
    network = json.loads(sh("docker", "network", "inspect", "kind"))[0]
    host = next(c["Gateway"] for c in network["IPAM"]["Config"] if "." in c.get("Gateway", ""))
    node = json.loads(sh("docker", "inspect", "kind-control-plane"))[0]
    node_ip = node["NetworkSettings"]["Networks"]["kind"]["IPAddress"]
    pod = json.loads(kubectl("get", "pod", "-l", "istio=ingressgateway", "-o", "json"))["items"][0]
    pod_name, pod_ip = pod["metadata"]["name"], pod["status"]["podIP"]
    # Talk to the gateway pod itself: its Service has none of the test ports.
    sh("sudo", "ip", "route", "replace", f"{pod_ip}/32", "via", node_ip)

    def admin(method, path):
        return kubectl("exec", pod_name, "-c", "istio-proxy", "--", "pilot-agent", "request", method, path)

    def read_log():
        # Istio's log format appends the thread to every line.
        return re.sub(r"\tthread=\d+$", "", kubectl("logs", pod_name, "-c", "istio-proxy"), flags=re.M)

    def stats():
        lines = (line.partition(": ") for line in admin("GET", "stats?filter=wasmcustom").splitlines())
        return {name.strip(): value.strip() for name, _, value in lines}

    e2e.HOST, e2e.stats = pod_ip, stats
    e2e.backends.start("0.0.0.0")
    e2e.HEALTH.start("0.0.0.0")
    plugin_images.publish(wasm_dir)
    try:
        admin("POST", "logging?wasm=info")
        items = list(resources(host))
        kubectl("apply", "-f", "-", stdin=json.dumps({"apiVersion": "v1", "kind": "List", "items": items}))
        # A listener opens once the gateway has fetched and started its plugin.
        for name, port in [(n, p) for n, (p, _) in e2e.PLUGINS.items()] + [
                ("ext_authz_open", e2e.AUTHZ_OPEN_PORT), ("tcp_quota", e2e.TCP_PORT)]:
            e2e.check(f"{name}: loaded from the registry by Istio", e2e.eventually(lambda: e2e.listening(port), 60))
        e2e.run_tests([lambda: e2e.test_http_headers(read_log), e2e.test_api_key_auth, e2e.test_rate_limit,
                       e2e.test_pii_mask, e2e.test_ext_authz, e2e.test_ext_authz_body,
                       e2e.test_ext_authz_fail_open, e2e.test_ai_guard, e2e.test_tcp_quota,
                       e2e.test_minimal, e2e.test_deflate, e2e.test_grpc_health, e2e.test_metrics])
    finally:
        e2e.HEALTH.server.stop(None)
        plugin_images.stop()
    e2e.finish("Istio end-to-end", read_log)


if __name__ == "__main__":
    main()
