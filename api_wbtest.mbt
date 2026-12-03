///|
test "callout headers use ASCII case-insensitive first-match semantics" {
  let response : HttpCallResponse = {
    status_code: 200,
    headers: [("X-Trace", "first"), ("x-trace", "second"), ("key", "ascii")],
    body: b"",
    trailers: [],
  }
  assert_eq(response.header("X-TRACE"), Some("first"))
  assert_eq(response.header("Key"), None)
}

///|
test "only HTTP status codes in the three-digit 100-599 range are recognized" {
  for status in ["", "42", "099", "600", "9999", "0200", "2x0"] {
    assert_eq(parse_status(status), 0)
  }
  assert_eq(parse_status("100"), 100)
  assert_eq(parse_status("207"), 207)
  assert_eq(parse_status("599"), 599)
}

///|
fn assert_bad_argument(f : () -> Unit raise HostError) -> Unit raise {
  try f() catch {
    HostError(_, status) => assert_eq(status, BadArgument)
  } noraise {
    _ => fail("expected a BadArgument before contacting the host")
  }
}

///|
test "buffer windows reject negative offsets or sizes before host dispatch" {
  for (start, size) in [(-1, 0), (0, -1)] {
    assert_bad_argument(() => ignore(get_buffer(HttpRequestBody, start~, size~)))
    assert_bad_argument(() => set_buffer(HttpRequestBody, start, size, b"x"))
  }
}

///|
test "signed timer durations cannot wrap into long unsigned waits" {
  assert_bad_argument(() => set_tick_period_ms(-1))
  assert_bad_argument(() => {
    ignore(dispatch_http_call("example", [], timeout_ms=-1, fn(_) { () }))
  })
}

///|
test "property path components cannot contain their on-wire separator" {
  let path = ["request", "label\u{0}name"]
  assert_bad_argument(() => ignore(get_property(path)))
  assert_bad_argument(() => set_property(path, b"x"))
}

///|
test "callout repeated headers preserve field order, boundaries and empty values" {
  let response : HttpCallResponse = {
    status_code: 200,
    headers: [
      ("Set-Cookie", "session=a; Expires=Wed, 21 Oct 2026 07:28:00 GMT"),
      ("X-Trace", ""),
      ("set-cookie", "theme=dark"),
    ],
    body: b"",
    trailers: [("Set-Cookie", "not-a-response-header")],
  }
  assert_eq(response.header_values("SET-COOKIE"), [
    "session=a; Expires=Wed, 21 Oct 2026 07:28:00 GMT", "theme=dark",
  ])
  assert_eq(response.header_values("x-trace"), [""])
  assert_eq(response.header_values("absent"), [])
}
