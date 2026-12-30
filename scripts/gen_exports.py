#!/usr/bin/env python3
"""Generate the proxy-wasm export shims (exports.mbt) of plugin packages, and
set the package kind and the exported memory name in their moon.pkg. Other
entries in moon.pkg, including other `options(...)` keys such as `targets`,
are kept. Needs moonc 1.0 or later (`#export_name`).

  python3 scripts/gen_exports.py              # every package under examples/
  python3 scripts/gen_exports.py path/to/pkg  # your own plugin package(s)
  python3 scripts/gen_exports.py --check      # CI: fail if anything is stale

By default every entry point is exported, and the host calls all of them on
every request, even those the plugin leaves at their default. A plugin can
name the callbacks it uses; the host then skips the others:

  python3 scripts/gen_exports.py --callbacks on_request_headers,on_log path/to/pkg

The list is kept in exports.mbt and reused by later runs; `--callbacks all`
goes back to everything. A callback that is implemented but not listed would
silently never run, so the script refuses to continue if it finds one. It
reads the package's own sources only: list callbacks that come from another
package yourself.
"""
import argparse, pathlib, re, sys

# (export name, params, returns, sdk function)
EXPORTS = [
    ("proxy_abi_version_0_2_1", [], None, None),
    ("proxy_on_memory_allocate", ["size"], "Int32", "memory_allocate"),
    ("proxy_on_context_create", ["context_id", "parent_id"], None, "abi_on_context_create"),
    ("proxy_on_vm_start", ["context_id", "config_size"], "Int32", "abi_on_vm_start"),
    ("proxy_on_configure", ["context_id", "config_size"], "Int32", "abi_on_configure"),
    ("proxy_on_tick", ["context_id"], None, "abi_on_tick"),
    ("proxy_on_queue_ready", ["context_id", "queue_id"], None, "abi_on_queue_ready"),
    ("proxy_on_done", ["context_id"], "Int32", "abi_on_done"),
    ("proxy_on_log", ["context_id"], None, "abi_on_log"),
    ("proxy_on_delete", ["context_id"], None, "abi_on_delete"),
    ("proxy_on_request_headers", ["context_id", "num_headers", "end_of_stream"], "Int32", "abi_on_request_headers"),
    ("proxy_on_request_body", ["context_id", "body_size", "end_of_stream"], "Int32", "abi_on_request_body"),
    ("proxy_on_request_trailers", ["context_id", "num_trailers"], "Int32", "abi_on_request_trailers"),
    ("proxy_on_response_headers", ["context_id", "num_headers", "end_of_stream"], "Int32", "abi_on_response_headers"),
    ("proxy_on_response_body", ["context_id", "body_size", "end_of_stream"], "Int32", "abi_on_response_body"),
    ("proxy_on_response_trailers", ["context_id", "num_trailers"], "Int32", "abi_on_response_trailers"),
    ("proxy_on_new_connection", ["context_id"], "Int32", "abi_on_new_connection"),
    ("proxy_on_downstream_data", ["context_id", "data_size", "end_of_stream"], "Int32", "abi_on_downstream_data"),
    ("proxy_on_downstream_connection_close", ["context_id", "peer_type"], None, "abi_on_downstream_connection_close"),
    ("proxy_on_upstream_data", ["context_id", "data_size", "end_of_stream"], "Int32", "abi_on_upstream_data"),
    ("proxy_on_upstream_connection_close", ["context_id", "peer_type"], None, "abi_on_upstream_connection_close"),
    ("proxy_on_http_call_response", ["context_id", "token", "num_headers", "body_size", "num_trailers"], None, "abi_on_http_call_response"),
    ("proxy_on_grpc_receive_initial_metadata", ["context_id", "token", "num_elements"], None, "abi_on_grpc_receive_initial_metadata"),
    ("proxy_on_grpc_receive", ["context_id", "token", "message_size"], None, "abi_on_grpc_receive"),
    ("proxy_on_grpc_receive_trailing_metadata", ["context_id", "token", "num_elements"], None, "abi_on_grpc_receive_trailing_metadata"),
    ("proxy_on_grpc_close", ["context_id", "token", "status_code"], None, "abi_on_grpc_close"),
    ("proxy_on_foreign_function", ["context_id", "function_id", "data_size"], None, "abi_on_foreign_function"),
]

# The SDK itself needs these, whatever the plugin implements.
REQUIRED = {"proxy_abi_version_0_2_1", "proxy_on_memory_allocate", "proxy_on_context_create",
            "proxy_on_vm_start", "proxy_on_configure", "proxy_on_delete"}
OPTIONAL = [name.removeprefix("proxy_") for name, *_ in EXPORTS if name not in REQUIRED]

# trait methods whose entry point has another name
METHODS = {"on_plugin_done": "on_done", "on_downstream_close": "on_downstream_connection_close",
           "on_upstream_close": "on_upstream_connection_close"}
GRPC = ["on_grpc_receive_initial_metadata", "on_grpc_receive",
        "on_grpc_receive_trailing_metadata", "on_grpc_close"]
# SDK functions whose answer arrives through a callback
CALLS = {"dispatch_http_call": ["on_http_call_response"],
         "dispatch_grpc_call": GRPC, "open_grpc_stream": GRPC}
MARKER = "// Callbacks: "

def parse_callbacks(text):
    """The callbacks named in a comma-separated list, in ABI order; None is all."""
    names = {n.strip() for n in text.split(",") if n.strip()}
    if names == {"all"}:
        return None
    unknown = sorted(names - set(OPTIONAL))
    if unknown or not names:
        raise SystemExit(f"unknown callbacks: {', '.join(unknown) or '(empty list)'}\n"
                         f"use all, or any of: {', '.join(OPTIONAL)}")
    return [n for n in OPTIONAL if n in names]

def saved_callbacks(path):
    """The list an earlier run stored in exports.mbt; None is all."""
    if path.exists():
        for line in path.read_text().splitlines():
            if line.startswith(MARKER):
                return parse_callbacks(line[len(MARKER):])
    return None

def used_callbacks(d):
    """Callback -> why the package needs it, from its own non-test sources."""
    used = {}
    for path in sorted(d.glob("*.mbt")):
        if path.name == "exports.mbt" or path.stem.endswith(("_test", "_wbtest")):
            continue
        code = re.sub(r"^\s*//.*$", "", path.read_text(), flags=re.M)
        for method in re.findall(r"\bimpl\b[^{]*?\bwith\s+(?:fn\s+)?(on_\w+)", code):
            name = METHODS.get(method, method)
            if name in OPTIONAL:
                used.setdefault(name, f"{path.name} implements {method}")
        for call, names in CALLS.items():
            if re.search(rf"\b{call}\b", code):
                for name in names:
                    used.setdefault(name, f"{path.name} uses {call}")
    return used

def shim(callbacks=None):
    out = ["// Generated by scripts/gen_exports.py. Do not edit.",
           "// proxy-wasm ABI v0.2.1 entry points; each forwards to the SDK."]
    if callbacks is not None:
        out.append(MARKER + ",".join(callbacks))
    out.append("")
    for name, params, ret, target in EXPORTS:
        if callbacks is not None and name not in REQUIRED and name.removeprefix("proxy_") not in callbacks:
            continue
        sig = ", ".join(f"{p} : Int32" for p in params)
        out.append("///|")
        out.append(f'#export_name("{name}")')
        if target is None:
            out.append(f"pub fn {name}() -> Unit {{")
            out.append("  ()")
        else:
            r = f" -> {ret}" if ret else " -> Unit"
            line = f"pub fn {name}({sig}){r} {{"
            if len(line) > 80:  # wrap the way `moon fmt` does
                line = (f"pub fn {name}(\n" + "".join(f"  {p} : Int32,\n" for p in params)
                        + f"){r} {{")
            out.append(line)
            call = f"  @moonproxy.{target}({', '.join(params)})"
            if len(call) > 80:
                call = f"  @moonproxy.{target}(\n    {', '.join(params)},\n  )"
            out.append(call)
        out.append("}")
        out.append("")
    return "\n".join(out)

LINK = '  link: { "wasm": { "export-memory-name": "memory" } },\n'
PKGTYPE = 'pkgtype(kind: "foreign_library")'

def match_close(text, i):
    """Index just past the bracket that closes text[i] (skipping strings)."""
    depth, in_str = 0, False
    while i < len(text):
        c = text[i]
        if in_str:
            if c == "\\":
                i += 1
            elif c == '"':
                in_str = False
        elif c == '"':
            in_str = True
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
            if depth == 0:
                return i + 1
        i += 1
    raise SystemExit("unbalanced brackets in moon.pkg")

def with_pkgtype(pkg):
    """moon.pkg text declaring a package whose exports the host calls."""
    m = re.search(r'^pkgtype\([^)]*\)', pkg, re.M)
    if m:
        return pkg[:m.start()] + PKGTYPE + pkg[m.end():]
    at = pkg.find("options(")
    if at < 0:
        return pkg.rstrip() + "\n\n" + PKGTYPE + "\n"
    return pkg[:at] + PKGTYPE + "\n\n" + pkg[at:]

def with_link(pkg):
    """moon.pkg text with the wasm link entry set, other options kept."""
    start = pkg.find("options(")
    if start < 0:
        return pkg.rstrip() + "\n\noptions(\n" + LINK + ")\n"
    open_paren = start + len("options")
    end = match_close(pkg, open_paren)
    body = pkg[open_paren + 1:end - 1]
    m = re.search(r'(^|\n)([ \t]*)link\s*:\s*\{', body)
    if m:
        brace = m.end() - 1
        stop = match_close(body, brace)
        if body[stop:stop + 1] == ",":
            stop += 1
        if body[stop:stop + 1] == "\n":
            stop += 1
        line_start = m.start() + (1 if m.group(1) else 0)
        body = body[:line_start] + LINK + body[stop:]
    else:
        if not body.endswith("\n"):
            body = body.rstrip() + "\n"
        if body.strip() and not body.rstrip().endswith(","):
            body = body.rstrip() + ",\n"
        body = body + LINK
    return pkg[:open_paren + 1] + body + pkg[end - 1:]

def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--check", action="store_true", help="check without writing")
    parser.add_argument("--callbacks", metavar="LIST",
                        help="export only these callbacks (comma-separated), or all")
    parser.add_argument("packages", type=pathlib.Path, nargs="*")
    args = parser.parse_intermixed_args()
    check, dirs = args.check, args.packages
    if args.callbacks is not None and not dirs:
        parser.error("--callbacks needs the package it applies to")
    if not dirs:
        dirs = sorted(p for p in pathlib.Path("examples").iterdir() if (p / "moon.pkg").exists())
    selected = {}
    for d in dirs:
        chosen = (saved_callbacks(d / "exports.mbt") if args.callbacks is None
                  else parse_callbacks(args.callbacks))
        if chosen is not None:
            missing = [f"{name} ({why})" for name, why in used_callbacks(d).items() if name not in chosen]
            if missing:
                raise SystemExit(f"{d}: these callbacks are used but not in the list, so the host "
                                 "would never call them:\n  " + "\n  ".join(missing) +
                                 "\nadd them with --callbacks, or use --callbacks all")
        selected[d] = chosen
    stale = []
    for d in dirs:
        want = {d / "exports.mbt": shim(selected[d])}
        want[d / "moon.pkg"] = with_link(with_pkgtype((d / "moon.pkg").read_text()))
        for path, text in want.items():
            if not path.exists() or path.read_text() != text:
                stale.append(str(path))
                if not check:
                    path.write_text(text)
    if check and stale:
        print("out of date, run scripts/gen_exports.py:", *stale, sep="\n  ")
        sys.exit(1)

if __name__ == "__main__":
    main()
