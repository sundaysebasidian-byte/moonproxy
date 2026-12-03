#!/usr/bin/env python3
"""Verify the exact source ZIP produced by moon package against a Git revision."""
import argparse
import hashlib
from pathlib import Path
import subprocess
import sys
import tomllib
from zipfile import ZipFile

REQUIRED = {"LICENSE", "NOTICE", "README.md", "moon.mod", "moon.pkg"}


def git(*args):
    return subprocess.check_output(("git", *args))


def verify(archive, revision):
    tracked = {
        name.decode("utf-8")
        for name in git("ls-tree", "-r", "--name-only", "-z", revision).split(b"\0")
        if name and not name.startswith(b".")
    }
    with ZipFile(archive) as source:
        members = source.namelist()
        names = set(members)
        if len(names) != len(members):
            raise ValueError("duplicate archive entries")
        if missing := REQUIRED - names:
            raise ValueError("missing required source files: " + ", ".join(sorted(missing)))
        if names != tracked:
            raise ValueError(
                f"archive differs from tracked source: extra={sorted(names - tracked)}, "
                f"missing={sorted(tracked - names)}"
            )
        for name in sorted(names):
            if name.endswith((".wasm", ".a", ".so", ".dylib", ".dll", ".exe")):
                raise ValueError(f"binary outside the source-only release policy: {name}")
            if source.read(name) != git("show", f"{revision}:{name}"):
                raise ValueError(f"archive content differs from Git: {name}")
        module = tomllib.loads(source.read("moon.mod").decode("utf-8"))
        if module.get("license") != "Apache-2.0":
            raise ValueError("moon.mod must declare Apache-2.0 for this release")
        if not source.read("NOTICE").strip():
            raise ValueError("NOTICE is empty")
    return module, len(names)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--revision", default="HEAD")
    args = parser.parse_args()
    try:
        module, count = verify(args.archive, args.revision)
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        print(f"source archive check failed: {error}", file=sys.stderr)
        return 1
    print(f"{module['name']} {module['version']}: {count} source files verified")
    with args.archive.open("rb") as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    print(f"SHA256 {digest}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
