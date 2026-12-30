"""Publishes the example plugins to a local OCI registry, the way Istio and
Higress users ship theirs: one image per plugin with `plugin.wasm` in it.

Run as `python3 e2e/plugin_images.py IMAGE`, it pulls IMAGE with retries.
"""
import subprocess
import sys
import time
from pathlib import Path

REGISTRY_IMAGE = "registry:2.8.3"
PORT = 5000


def pull(image, attempts=4):
    """Pull an image, retrying: a registry that fails once is no test result."""
    for n in range(1, attempts + 1):
        p = subprocess.run(["docker", "pull", "-q", image], capture_output=True, text=True)
        if p.returncode == 0:
            return
        print(f"pull {n}/{attempts} of {image} failed: {p.stderr.strip()}", file=sys.stderr, flush=True)
        if n < attempts:
            time.sleep(5 * n)
    raise RuntimeError(f"cannot pull {image}")


def publish(wasm_dir):
    """Push `<wasm_dir>/<name>.wasm` as localhost:5000/<name>:e2e."""
    subprocess.run(["docker", "rm", "-f", "moonproxy-registry"], capture_output=True)
    pull(REGISTRY_IMAGE)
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


if __name__ == "__main__":
    pull(sys.argv[1])
