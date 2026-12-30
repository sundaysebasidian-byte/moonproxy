# Changelog

## 0.4.1

The SDK itself is unchanged; this release fixes example plugins.

- The example plugins `ai_guard`, `ext_authz`, `api_key_auth` and `rate_limit`
  refuse to start on a setting of the wrong type. Before, `ai_guard` read
  `"allowed_models": "gpt-4o-mini"` (text instead of a list) as "no list" and
  allowed every model, and `ext_authz` read `"copy_back": "x-user-id"` the
  same way and let a client forge that header.
- Tests for the parts of the public API the examples do not use: trailers,
  whole header maps, TCP data, ticks, queues, shutdown, log levels.

## 0.4.0

No breaking changes: plugins written for 0.3.0 build unchanged.

- `gen_exports.py --callbacks LIST` exports only the callbacks a plugin uses,
  so the host skips the others on every request. Without it everything is
  exported, as before. The script refuses a list that leaves out a callback
  the package implements. `http_headers` uses it.
- `check_wasm.cjs --exports exports.mbt` checks a module against its own list;
  without it, every entry point is still required.
- `log_bytes`, `replace_header_bytes` and `add_header_bytes` take `Bytes`, so a
  plugin can handle header values without converting them to `String` and
  back. A custom `Host` needs no change.
- Each request allocates less inside the SDK. Short ASCII header names, values
  and log lines are passed to the host without allocating.
- The benchmark plugin, which uses all of the above, now adds about 1.3 times
  the per-request overhead of the Rust SDK instead of about 1.9 times. See
  `bench/README.md`.

## 0.3.0

No breaking changes: plugins written for 0.2.0 build unchanged.

- New package `higress`: `Rules` supports the `matchRules` of a Higress
  `WasmPlugin`, a configuration per route, domain or service. A plugin that
  uses it still takes a plain configuration in Envoy and Istio.
  `api_key_auth` does, and CI checks it in Higress.
- CI runs the end-to-end tests and the README quick start in Envoy 1.37.11,
  1.38.9, 1.39.6 and 1.40.2 as well as 1.34.1. No change to the SDK was
  needed.
- CI also loads the example plugins into real gateways and sends the same
  checks through them: Istio 1.31.6 and 1.32.2 (`TrafficExtension` and
  `WasmPlugin`), Higress 2.2.8 (`WasmPlugin`, all but `tcp_quota`). The SDK
  worked in both unchanged; `docs/deploy.md` shows the resources.

## 0.2.0

Requires moonc 1.0.0-rc3 or later.

- gRPC: `dispatch_grpc_call` for unary calls, `open_grpc_stream` with a
  `GrpcStreamHandler` for client, server and bidirectional streams. Callbacks
  run in the stream that made the call and follow `error_policy`, as HTTP
  callouts do. Calls still in flight are cancelled when their stream ends.
- Foreign functions: `call_foreign_function` and
  `RootContext::on_foreign_function`.
- The emulator covers both: inspect calls and streams, answer them as the
  server, register host functions.
- New examples: `grpc_health` turns traffic away while the backend's gRPC
  health status is not SERVING; `deflate` compresses responses with Envoy's
  `compress` function. Both run in Envoy in CI.
- `gen_exports.py` writes `#export_name` attributes and `pkgtype` instead of
  the deprecated `link.wasm.exports` list.
- README: a quick start that goes from an empty directory to a plugin
  answering requests in Envoy, with the configuration to run it.

Upgrading: run `gen_exports.py` again in every plugin package. The
`BufferType` enum has a new variant, `ForeignFunctionArguments`, so an
exhaustive `match` on it needs one more case.

## 0.1.2

- Read all values of a repeated HTTP callout response header with
  `HttpCallResponse::header_values`, without changing the first-match API.
- Make the emulator report the final status of a rewritten local response.
- Omit query strings from the response-header example's request log without
  modifying the request forwarded upstream.
- Verify the source archive's license, notice and exact tracked contents.
- Build a separate consumer from the archive, run its plugin tests, and
  verify the resulting Wasm ABI in the pinned-toolchain job.

## 0.1.1

- Match HTTP callout response header names case-insensitively and keep the
  first match. Malformed response status values are reported as unknown.
- Reject negative buffer ranges and durations before they reach the host,
  and reject property path segments that cannot be represented by the ABI.
- Make the test host stop after a rejected VM start, stop forwarding
  terminated streams, and close trailer maps when a paused stream resumes.
  Inspection results cannot mutate host state. Shared queues use a deque
  so draining a backlog does not shift the remaining items.
- Reject invalid configuration in the header, authorization, and TCP quota
  examples; canonicalize configured authorization header names. Count each
  masked response once even when it contains multiple masked SSE events.
- Make the verification tools reject invalid Wasm and incomplete benchmark
  runs, clean up only the current invocation's Envoy container, and check
  SSE flushing and TCP relay without depending on scheduling or packet
  boundaries.

- Byte-exact header API: `get_header_bytes`, `get_header_map_bytes`,
  `set_header_map_bytes`, plus `serialize_map_bytes` / `deserialize_map_bytes`.
  Header values may contain obs-text (RFC 9110), which the text API decodes
  to U+FFFD; the new functions keep the original bytes.
- The header map decoder now requires the NUL after every name and value,
  like proxy-wasm-cpp-host, and reports `ParseFailure` otherwise.
- Seeded randomized tests for the header map codec: round trips, every
  truncation, and corrupted input.
- `docs/api.md`: table mapping each proxy-wasm host call and callback to the
  moonproxy function and the Rust SDK function.
- `LogLevel` gets a plain `compare` method instead of a derived `Compare`,
  so it builds without deprecation warnings on both the pinned toolchain and
  the latest one (which deprecates `Compare::op_lt` and friends). Buffer
  writes use `write_bytesview`, as the latest core library asks.

## 0.1.0

First release.

- proxy-wasm ABI v0.2.1 SDK: HTTP and TCP filters, header/body/trailer access,
  local responses, HTTP callouts with an eagerly read `HttpCallResponse?`,
  shared data with CAS, shared queues, metrics, properties, timers, logging.
- Error policy per root context (`FailOpen` / `FailClosed`), applied to every
  callback including callout callbacks; in the response phase `FailClosed`
  resets the stream (`reset_http_stream`) instead of sending a 500.
- HTTP or TCP context objects are created on the first callback, so one root
  can serve both kinds of filter.
- Stream end follows Envoy: `on_log`, `on_done`, `on_delete` for HTTP
  (`on_done`, `on_log`, `on_delete` for TCP); a stream no callback saw is
  still logged. `get_plugin_configuration` raises outside `on_plugin_start`,
  where Envoy no longer serves the configuration.
- `proxytest`: in-process host modelled on Envoy (header map lifetimes, buffer
  `copyFrom` semantics, `Pause` on headers stopping the whole direction as in
  proxy-wasm-cpp-host, deferred local responses, stream reset, cluster
  lookup, CAS conflict injection).
- Examples: http_headers, api_key_auth, rate_limit, ext_authz, pii_mask,
  ai_guard, tcp_quota, minimal.
  - pii_mask: grouped (space or hyphen) and `+86` numbers, 15-digit IDs,
    bodies without `content-type`, `range` stripped, server-sent events
    masked and released event by event.
  - ai_guard: dot segments, backslashes and `;` parameters normalised before
    matching; `n` / `best_of` capped by `max_choices`.
  - rate_limit: bucket numbers use a seeded FNV-1a with the seed shared
    through shared data; IPv6 clients grouped by /64.
  - tcp_quota: rejects fractional or negative `max_bytes`; data held after
    the cut is not counted twice.
- `proxytest` drops request body and trailers after a local response, as
  Envoy does.
- Tooling: export generator, wasm ABI checker, a JS proxy-wasm host that
  drives the compiled modules through the raw ABI (memory and reference
  counting checks), Envoy end-to-end test, benchmark against the proxy-wasm
  Rust SDK.
