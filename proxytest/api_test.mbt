///|
/// The parts of the public API that the examples do not use, and the
/// callbacks of a root context.

///|
/// Callbacks for the response side and for TCP, given as closures.
struct Calls {
  resp_headers : () -> Unit raise
  resp_body : () -> Unit raise
  resp_trailers : () -> Unit raise
  req_trailers : () -> Unit raise
  downstream : () -> @moonproxy.Action raise
  upstream : () -> @moonproxy.Action raise
  closed : (String, @moonproxy.PeerType) -> Unit raise
}

///|
fn Calls::new(
  resp_headers~ : () -> Unit raise = () => (),
  resp_body~ : () -> Unit raise = () => (),
  resp_trailers~ : () -> Unit raise = () => (),
  req_trailers~ : () -> Unit raise = () => (),
  downstream~ : () -> @moonproxy.Action raise = () => Continue,
  upstream~ : () -> @moonproxy.Action raise = () => Continue,
  closed~ : (String, @moonproxy.PeerType) -> Unit raise = (_, _) => (),
) -> Calls {
  {
    resp_headers,
    resp_body,
    resp_trailers,
    req_trailers,
    downstream,
    upstream,
    closed,
  }
}

///|
impl @moonproxy.HttpContext for Calls with fn on_response_headers(self, _, _) {
  (self.resp_headers)()
  Continue
}

///|
impl @moonproxy.HttpContext for Calls with fn on_response_body(self, _, _) {
  (self.resp_body)()
  Continue
}

///|
impl @moonproxy.HttpContext for Calls with fn on_response_trailers(self, _) {
  (self.resp_trailers)()
  Continue
}

///|
impl @moonproxy.HttpContext for Calls with fn on_request_trailers(self, _) {
  (self.req_trailers)()
  Continue
}

///|
impl @moonproxy.TcpContext for Calls with fn on_downstream_data(self, _, _) {
  (self.downstream)()
}

///|
impl @moonproxy.TcpContext for Calls with fn on_upstream_data(self, _, _) {
  (self.upstream)()
}

///|
impl @moonproxy.TcpContext for Calls with fn on_downstream_close(self, peer) {
  (self.closed)("downstream", peer)
}

///|
impl @moonproxy.TcpContext for Calls with fn on_upstream_close(self, peer) {
  (self.closed)("upstream", peer)
}

///|
struct CallsRoot {
  calls : Calls
  tcp : Bool
}

///|
impl @moonproxy.RootContext for CallsRoot with fn new_http_context(self, _) {
  if self.tcp {
    None
  } else {
    Some(self.calls)
  }
}

///|
impl @moonproxy.RootContext for CallsRoot with fn new_tcp_context(self, _) {
  if self.tcp {
    Some(self.calls)
  } else {
    None
  }
}

///|
fn start_calls(
  calls : Calls,
  tcp~ : Bool = false,
) -> @proxytest.HostEmulator raise {
  @moonproxy.set_root_context(fn(_) { CallsRoot::{ calls, tcp, } })
  let emu = @proxytest.HostEmulator::new()
  assert_true(emu.start())
  emu
}

///|
test "whole header maps can be replaced on the request and the response" {
  let seen = []
  let emu = install(fn(_) {
    Fn::new(
      req_headers=fn() raise {
        @moonproxy.set_request_headers([(":path", "/new"), ("X-A", "1")])
        Continue
      },
      resp_headers=fn() raise {
        seen.push(@moonproxy.get_response_headers())
        @moonproxy.set_response_headers([(":status", "201")])
        Continue
      },
    )
  })
  let id = emu.init_http()
  let _ = emu.call_on_request_headers(id, [(":path", "/"), ("x-old", "1")])
  let _ = emu.call_on_response_headers(id, [(":status", "200"), ("x-b", "2")])
  assert_eq(emu.request_headers(id), [(":path", "/new"), ("x-a", "1")])
  assert_eq(seen, [[(":status", "200"), ("x-b", "2")]])
  assert_eq(emu.response_headers(id), [(":status", "201")])
}

///|
test "trailers can be read, edited and replaced in both directions" {
  let seen = []
  let emu = start_calls(
    Calls::new(
      req_trailers=fn() raise {
        @moonproxy.replace_request_trailer("x-t", "2")
        seen.push(@moonproxy.get_request_trailers())
        @moonproxy.set_request_trailers([("x-new", "1")])
        seen.push(@moonproxy.get_request_trailers())
      },
      resp_trailers=fn() raise {
        @moonproxy.replace_response_trailer("x-t", "2")
        seen.push(@moonproxy.get_response_trailers())
        @moonproxy.set_response_trailers([("x-new", "1")])
        seen.push(@moonproxy.get_response_trailers())
      },
    ),
  )
  let id = emu.init_http()
  let _ = emu.call_on_request_headers(id, [(":path", "/")])
  let _ = emu.call_on_request_trailers(id, [("x-t", "1")])
  let _ = emu.call_on_response_headers(id, [(":status", "200")])
  let _ = emu.call_on_response_trailers(id, [("x-t", "1")])
  assert_eq(seen, [
    [("x-t", "2")],
    [("x-new", "1")],
    [("x-t", "2")],
    [("x-new", "1")],
  ])
}

///|
test "a response body can be extended at both ends" {
  let emu = start_calls(
    Calls::new(resp_body=fn() raise {
      @moonproxy.prepend_response_body(b"<")
      @moonproxy.append_response_body(b">")
    }),
  )
  let id = emu.init_http()
  let _ = emu.call_on_request_headers(id, [(":path", "/")], end_of_stream=true)
  let _ = emu.call_on_response_headers(id, [(":status", "200")])
  let _ = emu.call_on_response_body(id, b"body", end_of_stream=true)
  assert_eq(emu.forwarded_response_body(id), b"<body>")
}

///|
test "TCP data can be rewritten in both directions" {
  let emu = start_calls(
    Calls::new(
      downstream=fn() raise {
        let data = @moonproxy.get_downstream_data()
        @moonproxy.replace_downstream_data(b"[" + data + b"]")
        Continue
      },
      upstream=fn() raise {
        let data = @moonproxy.get_upstream_data()
        @moonproxy.replace_upstream_data(b"(" + data + b")")
        Continue
      },
    ),
    tcp=true,
  )
  let id = emu.init_tcp()
  assert_eq(emu.call_on_new_connection(id), Continue)
  assert_eq(emu.call_on_downstream_data(id, b"in"), Continue)
  assert_eq(emu.call_on_upstream_data(id, b"out"), Continue)
  assert_eq(emu.downstream_data(id), b"[in]")
  assert_eq(emu.upstream_data(id), b"(out)")
}

///|
test "paused TCP data moves on resume_downstream; upstream cannot be resumed" {
  let refused = Ref(false)
  let emu = start_calls(
    Calls::new(downstream=fn() {
      @moonproxy.resume_upstream() catch {
        HostError(_, st) => refused.val = st == Unimplemented
      }
      Pause
    }),
    tcp=true,
  )
  let id = emu.init_tcp()
  let _ = emu.call_on_new_connection(id)
  assert_eq(emu.call_on_downstream_data(id, b"x"), Pause)
  // As in Envoy, whose `continueStream` has no upstream case.
  assert_true(refused.val)
  @moonproxy.resume_downstream()
  assert_eq(emu.downstream_data(id), b"x")
}

///|
test "TCP close callbacks report the side and who closed" {
  let seen = []
  let emu = start_calls(
    Calls::new(closed=(side, peer) => {
      seen.push((side, peer == Local, peer == Remote))
      if side == "upstream" {
        fail("close bug")
      }
    }),
    tcp=true,
  )
  let id = emu.init_tcp()
  let _ = emu.call_on_new_connection(id)
  emu.call_on_downstream_close(id)
  emu.call_on_upstream_close(id, peer=Local)
  assert_eq(seen, [("downstream", false, true), ("upstream", true, false)])
  // A raising close callback is logged; there is nothing left to reject.
  let errors = emu.logs(level=Error)
  assert_eq(errors.length(), 1)
  assert_true(errors[0].contains("on_upstream_close"))
}

///|
test "FailOpen keeps a TCP connection open when a callback raises" {
  let emu = start_calls(
    Calls::new(downstream=fn() raise { fail("tcp bug") }),
    tcp=true,
  )
  let id = emu.init_tcp()
  let _ = emu.call_on_new_connection(id)
  assert_eq(emu.call_on_downstream_data(id, b"x"), Continue)
  assert_false(emu.downstream_closed(id))
  assert_eq(emu.logs(level=Error).length(), 1)
}

///|
struct Lifecycle {
  events : Array[String]
  broken : Bool
}

///|
impl @moonproxy.RootContext for Lifecycle with fn on_vm_start(self, size) {
  let config = @utf8.decode_lossy(@moonproxy.get_vm_configuration())
  self.events.push("vm \{size} \{config}")
  true
}

///|
impl @moonproxy.RootContext for Lifecycle with fn on_plugin_start(_, _) {
  @moonproxy.set_tick_period_ms(250)
  let _ = @moonproxy.register_shared_queue("jobs")
  true
}

///|
impl @moonproxy.RootContext for Lifecycle with fn on_tick(self) {
  if self.broken {
    fail("tick bug")
  }
  self.events.push("tick")
}

///|
impl @moonproxy.RootContext for Lifecycle with fn on_queue_ready(self, queue) {
  if self.broken {
    fail("queue bug")
  }
  while @moonproxy.dequeue_shared_queue(queue) is Some(item) {
    self.events.push("job \{@utf8.decode_lossy(item)}")
  }
}

///|
impl @moonproxy.RootContext for Lifecycle with fn on_plugin_done(self) {
  if self.broken {
    fail("done bug")
  }
  self.events.push("done")
  false
}

///|
test "a root context sees its VM configuration, ticks, queue items and shutdown" {
  let events = []
  @moonproxy.set_root_context(fn(_) { Lifecycle::{ events, broken: false, } })
  let emu = @proxytest.HostEmulator::new(vm_config=b"vm-cfg")
  assert_true(emu.start())
  assert_eq(emu.tick_period_ms(), 250)
  emu.tick()
  let queue = @moonproxy.resolve_shared_queue("", "jobs")
  @moonproxy.enqueue_shared_queue(queue, b"a")
  @moonproxy.enqueue_shared_queue(queue, b"b")
  emu.deliver_queue_ready()
  assert_false(emu.shutdown())
  assert_false(emu.done_called())
  @moonproxy.done()
  assert_true(emu.done_called())
  assert_eq(events, ["vm 6 vm-cfg", "tick", "job a", "job b", "done"])
}

///|
test "raising root callbacks are logged and do not block the shutdown" {
  @moonproxy.set_root_context(fn(_) { Lifecycle::{ events: [], broken: true, } })
  let emu = @proxytest.HostEmulator::new()
  assert_true(emu.start())
  emu.tick()
  @moonproxy.enqueue_shared_queue(
    @moonproxy.resolve_shared_queue("", "jobs"),
    b"a",
  )
  emu.deliver_queue_ready()
  assert_true(emu.shutdown())
  let errors = emu.logs(level=Error)
  assert_eq(errors.length(), 3)
  for i, name in ["on_tick", "on_queue_ready", "on_plugin_done"] {
    assert_true(errors[i].contains(name))
  }
}

///|
test "every log function uses its own level" {
  let emu = @proxytest.HostEmulator::new()
  @moonproxy.log_trace("trace")
  @moonproxy.log_debug("debug")
  @moonproxy.log_info("info")
  @moonproxy.log_warn("warn")
  @moonproxy.log_error("error")
  @moonproxy.log_critical("critical")
  let names = ["trace", "debug", "info", "warn", "error", "critical"]
  for i, name in names {
    let level = @moonproxy.LogLevel::from_int(i)
    assert_eq(level.to_string(), name)
    assert_eq(level.to_int(), i)
    assert_eq(emu.logs(level~), names[i:].to_owned())
    emu.set_log_level(level)
    assert_eq(@moonproxy.log_level(), level)
  }
}

///|
test "properties and shared data written by a plugin can be read back" {
  let emu = @proxytest.HostEmulator::new()
  @moonproxy.set_property(["my", "key"], b"v")
  assert_eq(@moonproxy.get_property(["my", "key"]), Some(b"v"))
  @moonproxy.set_shared_data("k", b"1")
  assert_eq(emu.shared_data("k"), Some(b"1"))
  assert_eq(emu.shared_data("none"), None)
}

///|
test "an unknown queue or metric raises the host's status" {
  let _ = @proxytest.HostEmulator::new()
  let failed = []
  let _ = @moonproxy.resolve_shared_queue("", "none") catch {
    HostError(op, st) => {
      failed.push("\{op} \{st}")
      0
    }
  }
  let _ = @moonproxy.dequeue_shared_queue(99) catch {
    HostError(op, st) => {
      failed.push("\{op} \{st}")
      None
    }
  }
  assert_eq(failed, [
    "resolve_shared_queue NotFound", "dequeue_shared_queue NotFound",
  ])
}

///|
test "callout trailers reach the callback" {
  let seen = []
  let emu = install(clusters=["svc"], fn(_) {
    Fn::new(req_headers=fn() raise {
      let req = [(":method", "GET"), (":path", "/"), (":authority", "svc")]
      let _ = @moonproxy.dispatch_http_call("svc", req, fn(r) {
        if r is Some(r) {
          seen.push((r.status_code, r.trailers))
        }
      })
      Pause
    })
  })
  let id = emu.init_http()
  let _ = emu.call_on_request_headers(id, [(":path", "/")])
  emu.call_on_http_call_response(
    emu.http_calls()[0].token,
    [(":status", "200")],
    b"",
    trailers=[("X-Sum", "abc")],
  )
  assert_eq(seen, [(200, [("x-sum", "abc")])])
}
