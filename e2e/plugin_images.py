"""Publishes the example plugins to a local OCI registry, the way Istio and
Higress users ship theirs: one image per plugin with `plugin.wasm` in it."""
import subprocess
from pathlib import Path

REGISTRY_IMAGE = "registry:2.8.3"
PORT = 5000


def publish(wasm_dir):
    """Push `<wasm_dir>/<name>.wasm` as localhost:5000/<name>:e2e."""
    subprocess.run(["docker", "rm", "-f", "moonproxy-registry"], capture_output=True)
    subprocess.run(["docker", "run", "-d", "--name", "moonproxy-registry",
                    "-p", f"{PORT}:5000", REGISTRY_IMAGE], check=True, stdout=subprocess.DEVNULL)
    for wasm in sorted(Path(wasm_dir).glob("*.wasm")):
        image = f"localhost:{PORT}/{wasm.stem}:e2e"
        subprocess.run(["docker", "build", "-q", "-t", image, "-f", "-", str(wasm.parent)],
                       input=f"FROM scratch\nCOPY {wasm.name} plugin.wasm\n".encode(),
                       check=True, stdout=subprocess.DEVNULL)
        subprocess.run(["docker", "push", "-q", image], check=True, stdout=subprocess.DEVNULL)


def stop():
    subprocess.run(["docker", "rm", "-f", "moonproxy-registry"], capture_output=True)
