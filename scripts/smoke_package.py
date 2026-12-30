#!/usr/bin/env python3
"""Build an independent sample plugin using only a verified source ZIP."""
import argparse
from pathlib import Path
import shutil
import subprocess
import tempfile
from zipfile import ZipFile

from check_source_archive import verify


def run(*args, cwd):
    subprocess.run(args, cwd=cwd, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    module, _ = verify(args.archive, "HEAD")

    with tempfile.TemporaryDirectory(prefix="moonproxy-consumer-") as temporary:
        workspace = Path(temporary)
        sdk = workspace / "sdk"
        consumer = workspace / "consumer"
        with ZipFile(args.archive) as source:
            source.extractall(sdk)
        consumer.mkdir()
        (workspace / "moon.work").write_text('members = ["consumer", "sdk"]\n')
        (consumer / "moon.mod").write_text(
            'name = "smoke/consumer"\n\n'
            f'import {{\n  "{module["name"]}@{module["version"]}",\n}}\n'
        )
        example = sdk / "examples/http_headers"
        for name in ("moon.pkg", "exports.mbt", "plugin.mbt", "plugin_test.mbt"):
            shutil.copyfile(example / name, consumer / name)
        run("moon", "test", "--target", "native", "--package", "smoke/consumer", cwd=consumer)
        run("moon", "build", "--target", "wasm", "--release", cwd=consumer)
        artifacts = [
            p for p in workspace.rglob("consumer.wasm")
            if "release" in p.parts and "build" in p.parts
        ]
        if len(artifacts) != 1:
            raise RuntimeError(f"expected one downstream Wasm, saw {artifacts}")
        run("node", str(sdk / "scripts/check_wasm.cjs"), str(artifacts[0]),
            "--exports", "exports.mbt", cwd=consumer)
        print("downstream header plugin: tests passed and Wasm ABI verified")


if __name__ == "__main__":
    main()
