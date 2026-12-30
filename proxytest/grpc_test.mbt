///|
/// gRPC and foreign functions, driven through the emulator.

///|
/// Records every stream callback as one line.
struct Recorder {
  events : Array[String]
  reply : Bytes?
}

///|
impl @moonproxy.GrpcStreamHandler for Recorder with fn on_initial_metadata(
  self,
  _,
  metadata,
) {
  self.events.push("initial \{metadata.length()} \{metadata[0].0}")
}

///|
impl @moonproxy.GrpcStreamHandler for Recorder with fn on_message(
  self,
  stream,
  message,
) {
  self.events.push("message \{message.length()}")
  if self.reply is Some(r) {
    stream.send(r)
  }
}

///|
impl @moonproxy.GrpcStreamHandler for Recorder with fn on_trailing_metadata(
  self,
  _,
  metadata,
) {
  self.events.push("trailing \{metadata.length()}")
}

///|
impl @moonproxy.GrpcStreamHandler for Recorder with fn on_close(
  self,
  code,
  message,
) {
  self.events.push("close \{code} \{message}")
}

///|
test "a unary call answers the stream that made it" {
  let got = []
  let emu = install(_ => {
    Fn::new(req_headers=() => {
      @moonproxy.dispatch_grpc_call(
        "auth",
        "demo.Auth",
        "Check",
        b"\x08\x01",
        metadata=[("X-Tenant", "t1")],
        timeout_ms=250,
        fn(r) raise {
          got.push((r.is_ok(), r.status_code, r.status_message, r.message))
          @moonproxy.replace_request_header(
            "x-caller",
            @moonproxy.current_context_id().to_string(),
          )
          @moonproxy.resume_http_request()
        },
      )
      |> ignore
      Pause
    })
  })
  let a = emu.init_http()
  let b = emu.init_http()
  assert_eq(emu.call_on_request_headers(a, [(":path", "/a")]), Pause)
  assert_eq(emu.call_on_request_headers(b, [(":path", "/b")]), Pause)
  let calls = emu.grpc_calls()
  assert_eq(calls.length(), 2)
  let sent = calls[0]
  assert_eq(
    (sent.upstream, sent.service, sent.rpc),
    ("auth", "demo.Auth", "Check"),
  )
  assert_eq(sent.metadata, [("x-tenant", "t1")])
  assert_eq((sent.message, sent.timeout_ms), (b"\x08\x01", 250))
  emu.call_on_grpc_call_response(
    calls[1].token,
    b"",
    status_code=14,
    status_message="no route",
  )
  emu.call_on_grpc_call_response(calls[0].token, b"yes")
  assert_eq(got, [(false, 14, "no route", b""), (true, 0, "", b"yes")])
  assert_true(emu.request_headers(a).contains(("x-caller", a.to_string())))
  assert_true(emu.request_headers(b).contains(("x-caller", b.to_string())))
  assert_false(emu.is_request_paused(a))
  assert_eq(@moonproxy.pending_grpc(), 0)
}

///|
test "an error in a gRPC callback follows the error policy" {
  for policy in [@moonproxy.ErrorPolicy::FailOpen, FailClosed] {
    let emu = install(policy~, _ => {
      Fn::new(req_headers=() => {
        let _ = @moonproxy.dispatch_grpc_call("a", "s", "m", b"", _ => {
          fail("boom")
        })
        Pause
      })
    })
    let id = emu.init_http()
    let _ = emu.call_on_request_headers(id, [(":path", "/")])
    emu.call_on_grpc_call_response(emu.grpc_calls()[0].token, b"")
    match policy {
      FailOpen => assert_eq(emu.request_resumes(id), 1)
      FailClosed =>
        assert_eq(
          emu.local_response(id).map(fn(r) { r.status_code }),
          Some(500),
        )
    }
  }
}

///|
test "calls in flight are cancelled with their stream" {
  let mut runs = 0
  let emu = install(_ => {
    Fn::new(req_headers=() => {
      let _ = @moonproxy.dispatch_grpc_call("a", "s", "m", b"", _ => runs += 1)
      let _ = @moonproxy.open_grpc_stream("a", "s", "w", Recorder::{
        events: [],
        reply: None,
      })
      Pause
    })
  })
  let id = emu.init_http()
  let _ = emu.call_on_request_headers(id, [(":path", "/")])
  assert_eq(@moonproxy.pending_grpc(), 2)
  emu.complete_stream(id)
  assert_eq(emu.grpc_calls().length(), 0)
  assert_eq(emu.grpc_streams().length(), 0)
  assert_eq(@moonproxy.pending_grpc(), 0)
  assert_eq(runs, 0)
}

///|
test "cancelling a call is final" {
  let emu = install(_ => Fn::new())
  let call = @moonproxy.dispatch_grpc_call("a", "s", "m", b"", _ => ())
  call.cancel()
  assert_eq(emu.grpc_calls().length(), 0)
  let again = try call.cancel() catch {
    HostError(_, st) => st
  } noraise {
    _ => Ok
  }
  assert_eq(again, NotFound)
}

///|
test "a bidirectional stream from first metadata to close" {
  let emu = install(_ => Fn::new())
  let handler = Recorder::{ events: [], reply: Some(b"ack"), }
  let stream = @moonproxy.open_grpc_stream(
    "a",
    "s",
    "Chat",
    metadata=[("k", "v")],
    handler,
  )
  let token = emu.grpc_streams()[0].token
  stream.send(b"hi")
  emu.call_on_grpc_stream_initial_metadata(token, [("Server", "x")])
  emu.call_on_grpc_stream_message(token, b"12345")
  emu.call_on_grpc_stream_message(token, b"")
  assert_eq(emu.grpc_streams()[0].sent, [b"hi", b"ack", b"ack"])
  stream.close()
  assert_true(emu.grpc_streams()[0].local_closed)
  // Half-closed: the server can still talk.
  emu.call_on_grpc_stream_trailing_metadata(token, [("a", "1"), ("b", "2")])
  emu.call_on_grpc_stream_close(token, status_message="bye")
  assert_eq(handler.events, [
    "initial 1 server", "message 5", "message 0", "trailing 2", "close 0 bye",
  ])
  assert_eq(emu.grpc_streams().length(), 0)
  assert_eq(@moonproxy.pending_grpc(), 0)
}

///|
test "a stream the server closes first is released on our side" {
  let emu = install(_ => Fn::new())
  let handler = Recorder::{ events: [], reply: None, }
  let _ = @moonproxy.open_grpc_stream("a", "s", "w", handler)
  emu.call_on_grpc_stream_close(emu.grpc_streams()[0].token, status_code=13)
  assert_eq(handler.events, ["close 13 "])
  assert_eq(emu.grpc_streams().length(), 0)
}

///|
test "a cancelled stream delivers nothing more" {
  let emu = install(_ => Fn::new())
  let handler = Recorder::{ events: [], reply: None, }
  let stream = @moonproxy.open_grpc_stream("a", "s", "w", handler)
  stream.cancel()
  assert_eq(emu.grpc_streams().length(), 0)
  let sent = try stream.send(b"") catch {
    HostError(_, st) => st
  } noraise {
    _ => Ok
  }
  assert_eq(sent, NotFound)
  assert_eq(handler.events, [])
}

///|
test "gRPC argument errors" {
  let emu = install(clusters=["known"], _ => Fn::new())
  let status = fn(f : () -> Unit raise @moonproxy.HostError) {
    try f() catch {
      HostError(_, st) => st
    } noraise {
      _ => @moonproxy.Status::Ok
    }
  }
  let call = fn(cluster : String, timeout_ms : Int32) {
    status(() => {
      let _ = @moonproxy.dispatch_grpc_call(
        cluster,
        "s",
        "m",
        b"",
        timeout_ms~,
        _ => (),
      )
    })
  }
  assert_eq(call("", 1), BadArgument)
  assert_eq(call("known", -1), BadArgument)
  // Envoy's answer for a cluster it does not have.
  assert_eq(call("typo", 1), ParseFailure)
  assert_eq(call("known", 1), Ok)
  assert_eq(emu.grpc_calls().length(), 1)
}

///|
/// Echoes foreign calls into the log and fails on function 9.
struct ForeignRoot {}

///|
impl @moonproxy.RootContext for ForeignRoot with fn on_foreign_function(
  _,
  id,
  arguments,
) {
  if id == 9 {
    fail("unsupported")
  }
  @moonproxy.log_info("foreign \{id} \{arguments.length()}")
}

///|
test "foreign functions in both directions" {
  @moonproxy.set_root_context(fn(_) { ForeignRoot::{ } })
  let emu = @proxytest.HostEmulator::new()
  assert_true(emu.start())
  emu.define_foreign_function("twice", fn(b) { (Ok, b + b) })
  assert_eq(@moonproxy.call_foreign_function("twice", b"ab"), b"abab")
  let missing = try @moonproxy.call_foreign_function("nope", b"") catch {
    HostError(_, st) => st
  } noraise {
    _ => Ok
  }
  assert_eq(missing, NotFound)
  emu.call_on_foreign_function(7, b"xyz")
  emu.call_on_foreign_function(8, b"")
  emu.call_on_foreign_function(9, b"")
  assert_eq(emu.logs(level=Info).length(), 3)
  assert_eq(emu.logs(level=Info)[:2].to_owned(), ["foreign 7 3", "foreign 8 0"])
  assert_true(emu.logs(level=Error)[0].contains("on_foreign_function"))
}
