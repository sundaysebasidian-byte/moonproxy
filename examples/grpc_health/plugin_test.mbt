///|
fn start(
  config~ : Bytes = b"{\"cluster\":\"backend\",\"service\":\"shop\"}",
) -> @proxytest.HostEmulator {
  let emu = @proxytest.HostEmulator::new(plugin_config=config, clusters=[
    "backend",
  ])
  guard emu.start() else { abort("plugin failed to start") }
  emu
}

///|
/// Status code of the local response, or 0 if the request went through.
fn get(emu : @proxytest.HostEmulator, path : String) -> Int32 {
  let id = emu.init_http()
  let action = emu.call_on_request_headers(id, [
    (":method", "GET"),
    (":path", path),
  ])
  match emu.local_response(id) {
    Some(r) => r.status_code
    None => if action == Continue { 0 } else { -1 }
  }
}

///|
const SERVING : Bytes = b"\x08\x01"

///|
const NOT_SERVING : Bytes = b"\x08\x02"

///|
test "traffic follows the watched health status" {
  let emu = start()
  // Not on_plugin_start: clusters may not be ready there.
  assert_eq(emu.grpc_streams().length(), 0)
  assert_eq(get(emu, "/"), 503)
  emu.tick()
  let streams = emu.grpc_streams()
  assert_eq(streams.length(), 1)
  assert_eq(streams[0].service, "grpc.health.v1.Health")
  assert_eq(streams[0].rpc, "Watch")
  assert_eq(streams[0].sent, [b"\x0a\x04shop"])
  assert_true(streams[0].local_closed)
  let watch = streams[0].token
  emu.call_on_grpc_stream_message(watch, SERVING)
  assert_eq(get(emu, "/"), 0)
  emu.call_on_grpc_stream_message(watch, NOT_SERVING)
  assert_eq(get(emu, "/"), 503)
  // An open stream is not opened twice.
  emu.tick()
  assert_eq(emu.grpc_streams().length(), 1)
}

///|
test "a broken watch is reopened and its last status forgotten" {
  let emu = start()
  emu.tick()
  let first = emu.grpc_streams()[0].token
  emu.call_on_grpc_stream_message(first, SERVING)
  emu.call_on_grpc_stream_close(
    first,
    status_code=14,
    status_message="upstream gone",
  )
  assert_eq(get(emu, "/"), 503)
  assert_eq(emu.grpc_streams().length(), 0)
  assert_eq(emu.logs(level=Warn), [
    "grpc_health: watch ended with status 14 upstream gone",
  ])
  emu.tick()
  let second = emu.grpc_streams()[0].token
  assert_true(second != first)
  emu.call_on_grpc_stream_message(second, SERVING)
  assert_eq(get(emu, "/"), 0)
}

///|
test "fail_open lets traffic through only while nothing is known" {
  let emu = start(config=b"{\"cluster\":\"backend\",\"fail_open\":true}")
  assert_eq(get(emu, "/"), 0)
  emu.tick()
  let watch = emu.grpc_streams()[0]
  // The empty service name is the protobuf default: an empty message.
  assert_eq(watch.sent, [b""])
  emu.call_on_grpc_stream_message(watch.token, b"")
  assert_eq(get(emu, "/"), 503)
}

///|
test "a malformed status message is logged and changes nothing" {
  let emu = start()
  emu.tick()
  let watch = emu.grpc_streams()[0].token
  emu.call_on_grpc_stream_message(watch, SERVING)
  for bad in [b"\x08", b"\x0a\x7f", b"\x0b", b"\x09\x00"] {
    emu.call_on_grpc_stream_message(watch, bad)
  }
  assert_eq(emu.logs(level=Error).length(), 4)
  assert_eq(get(emu, "/"), 0)
  // Unknown fields of every wire type are skipped.
  emu.call_on_grpc_stream_message(
    watch, b"\x12\x01x\x1d\x00\x00\x00\x00\x21\x00\x00\x00\x00\x00\x00\x00\x00\x08\x02",
  )
  assert_eq(get(emu, "/"), 503)
}

///|
test "check_path asks the backend with a unary call" {
  let emu = start()
  let check = fn(message : Bytes, status : Int32) raise {
    let id = emu.init_http()
    let action = emu.call_on_request_headers(id, [(":path", "/healthz")])
    assert_eq(action, Pause)
    let call = emu.grpc_calls()[0]
    assert_eq(call.rpc, "Check")
    assert_eq(call.message, b"\x0a\x04shop")
    assert_eq(call.timeout_ms, 1000)
    emu.call_on_grpc_call_response(
      call.token,
      message,
      status_code=status,
      status_message="say \"why\"",
    )
    guard emu.local_response(id) is Some(r) else { fail("no response") }
    (r.status_code, r.body)
  }
  assert_eq(check(SERVING, 0), (200, b"{\"status\":\"SERVING\"}"))
  debug_inspect(check(NOT_SERVING, 0).0, content="503")
  let (code, body) = check(b"", 4)
  assert_eq(code, 502)
  assert_eq(body, b"{\"grpc_status\":4,\"message\":\"say \\\"why\\\"\"}")
}

///|
test "configuration errors stop the plugin" {
  for
    config in [
      b"", b"[]", b"{}", b"{\"cluster\":\"\"}", b"{\"cluster\":\"b\",\"retry_ms\":0}",
      b"{\"cluster\":\"b\",\"check_path\":\"x\"}", b"{\"cluster\":\"b\",\"fail_open\":1}",
      b"{\"cluster\":\"b\",\"service\":1}",
    ] {
    let emu = @proxytest.HostEmulator::new(plugin_config=config)
    assert_false(emu.start())
  }
}
