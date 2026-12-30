///|
/// Stands in for Envoy's zlib: visible and length-changing.
fn start(config~ : Bytes = b"") -> @proxytest.HostEmulator {
  let emu = @proxytest.HostEmulator::new(plugin_config=config)
  emu.define_foreign_function("compress", fn(data) {
    (Ok, @utf8.encode("z(\{@utf8.decode_lossy(data)})"))
  })
  guard emu.start() else { abort("plugin failed to start") }
  emu
}

///|
fn request(
  emu : @proxytest.HostEmulator,
  verb~ : String = "GET",
  accept~ : String = "gzip, deflate",
) -> Int32 {
  let id = emu.init_http()
  emu.call_on_request_headers(
    id,
    [(":method", verb), (":path", "/"), ("accept-encoding", accept)],
    end_of_stream=true,
  )
  |> ignore
  id
}

///|
test "a chunked text body is compressed as a whole" {
  let emu = start()
  let id = request(emu)
  emu.call_on_response_headers(id, [
    (":status", "200"),
    ("content-type", "text/html; charset=utf-8"),
    ("content-length", "10"),
    ("etag", "\"v1\""),
  ])
  |> ignore
  debug_inspect(
    emu.response_headers(id),
    content=(
      #|[
      #|  (":status", "200"),
      #|  ("content-type", "text/html; charset=utf-8"),
      #|  ("etag", "W/\"v1\""),
      #|  ("vary", "accept-encoding"),
      #|  ("content-encoding", "deflate"),
      #|]
    ),
  )
  assert_eq(emu.call_on_response_body(id, b"hello", end_of_stream=false), Pause)
  assert_eq(emu.forwarded_response_body(id), b"")
  assert_eq(emu.call_on_response_body(id, b"world"), Continue)
  assert_eq(emu.forwarded_response_body(id), b"z(helloworld)")
}

///|
test "a body that ends with trailers is compressed too" {
  let emu = start()
  let id = request(emu)
  let _ = emu.call_on_response_headers(id, [
    (":status", "200"),
    ("content-type", "application/json"),
  ])
  let _ = emu.call_on_response_body(id, b"{}", end_of_stream=false)
  let _ = emu.call_on_response_trailers(id, [("x-sum", "1")])
  assert_eq(emu.forwarded_response_body(id), b"z({})")
}

///|
test "responses that must stay as they are" {
  let emu = start()
  let untouched = fn(id : Int32, extra : Array[(String, String)]) raise {
    let headers = [(":status", "200"), ("content-type", "text/plain")]
    // Later pairs replace the defaults.
    let headers = headers.filter(fn(h) { !extra.any(fn(e) { e.0 == h.0 }) })
    headers.append(extra)
    let _ = emu.call_on_response_headers(id, headers)
    assert_eq(emu.call_on_response_body(id, b"body"), Continue)
    assert_eq(emu.forwarded_response_body(id), b"body")
  }
  untouched(request(emu, accept="gzip"), [])
  untouched(request(emu, accept="gzip, deflate;q=0"), [])
  untouched(request(emu, accept="deflate ; q=0.0"), [])
  untouched(request(emu, verb="HEAD"), [])
  for
    header in [
      ("content-type", "image/png"),
      ("content-type", "text/event-stream"),
      ("content-encoding", "gzip"),
      ("cache-control", "public, No-Transform"),
      (":status", "206"),
    ] {
    untouched(request(emu), [header])
  }
}

///|
test "vary is announced even to clients that do not accept deflate" {
  let emu = start()
  let id = request(emu, accept="identity")
  let _ = emu.call_on_response_headers(id, [
    (":status", "200"),
    ("content-type", "text/plain"),
  ])
  assert_true(emu.response_headers(id).contains(("vary", "accept-encoding")))
  assert_false(
    emu.response_headers(id).any(fn(h) { h.0 == "content-encoding" }),
  )
}

///|
test "a host without the function resets instead of mislabelling the body" {
  let emu = @proxytest.HostEmulator::new()
  assert_true(emu.start())
  let id = request(emu)
  let _ = emu.call_on_response_headers(id, [
    (":status", "200"),
    ("content-type", "text/plain"),
  ])
  let _ = emu.call_on_response_body(id, b"body")
  assert_true(emu.was_reset(id))
  assert_eq(emu.forwarded_response_body(id), b"")
}

///|
test "content types are configurable and checked" {
  let emu = start(config=b"{\"content_types\":[\"Image/SVG\"]}")
  let id = request(emu)
  let _ = emu.call_on_response_headers(id, [
    (":status", "200"),
    ("content-type", "image/svg+xml"),
  ])
  let _ = emu.call_on_response_body(id, b"<svg/>")
  assert_eq(emu.forwarded_response_body(id), b"z(<svg/>)")
  for
    bad in [b"[]", b"{\"content_types\":\"text/\"}", b"{\"content_types\":[1]}"] {
    assert_false(@proxytest.HostEmulator::new(plugin_config=bad).start())
  }
}
