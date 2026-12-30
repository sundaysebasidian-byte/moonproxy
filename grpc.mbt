///|
/// gRPC calls and streams to an upstream cluster. Messages are raw protobuf
/// bytes: encode and decode them with the protobuf library of your choice.

///|
/// The outcome of a unary gRPC call.
pub(all) struct GrpcCallResponse {
  /// gRPC status: 0 is OK, 4 DEADLINE_EXCEEDED, 14 UNAVAILABLE, ...
  status_code : Int32
  /// The `grpc-message` of a failed call; empty on success.
  status_message : String
  /// The serialized reply; empty when the call failed.
  message : Bytes
}

///|
pub fn GrpcCallResponse::is_ok(self : GrpcCallResponse) -> Bool {
  self.status_code == 0
}

///|
/// A unary call in flight, returned by `dispatch_grpc_call`.
pub struct GrpcCall {
  token : Int32
}

///|
/// An open gRPC stream, returned by `open_grpc_stream`.
pub struct GrpcStream {
  token : Int32
}

///|
/// Callbacks of a gRPC stream. Every method has a default, so implement only
/// the ones you need. They run in the context that opened the stream, and an
/// error raised by one is handled by the root context's `error_policy`, as
/// for HTTP callouts.
pub(open) trait GrpcStreamHandler {
  fn on_initial_metadata(Self, GrpcStream, Array[(String, String)]) -> Unit raise = _
  /// One serialized message from the server.
  fn on_message(Self, GrpcStream, Bytes) -> Unit raise = _
  fn on_trailing_metadata(Self, GrpcStream, Array[(String, String)]) -> Unit raise = _
  /// The server ended the stream or it broke; nothing follows. Not called
  /// after `GrpcStream::cancel`.
  fn on_close(Self, status_code : Int32, status_message : String) -> Unit raise = _
}

///|
impl GrpcStreamHandler with fn on_initial_metadata(_, _, _) {
  ()
}

///|
impl GrpcStreamHandler with fn on_message(_, _, _) {
  ()
}

///|
impl GrpcStreamHandler with fn on_trailing_metadata(_, _, _) {
  ()
}

///|
impl GrpcStreamHandler with fn on_close(_, _, _) {
  ()
}

///|
priv struct PendingGrpcCall {
  origin : Origin
  callback : (GrpcCallResponse) -> Unit raise
}

///|
priv struct OpenGrpcStream {
  origin : Origin
  handler : &GrpcStreamHandler
}

///|
let grpc_calls : Map[Int32, PendingGrpcCall] = Map([])

///|
let grpc_streams : Map[Int32, OpenGrpcStream] = Map([])

///|
/// Call the unary method `service`/`rpc` (for example
/// `"grpc.health.v1.Health"`, `"Check"`) on the Envoy cluster `upstream`,
/// which must speak HTTP/2.
///
/// `callback` runs once with the reply or the error status. As with
/// `dispatch_http_call`, calls made inside it act on the stream that issued
/// the call. A call still in flight when its stream ends is cancelled.
pub fn dispatch_grpc_call(
  upstream : String,
  service : String,
  rpc : String,
  message : Bytes,
  metadata~ : Array[(String, String)] = [],
  timeout_ms~ : Int32 = 5000,
  callback : (GrpcCallResponse) -> Unit raise,
) -> GrpcCall raise HostError {
  guard timeout_ms >= 0 && upstream != "" else {
    raise HostError("dispatch_grpc_call", BadArgument)
  }
  let (st, token) = host().grpc_call(
    upstream,
    service,
    rpc,
    serialize_map(metadata),
    message,
    timeout_ms,
  )
  check("dispatch_grpc_call", st)
  grpc_calls[token] = { origin: Origin::current(), callback, }
  { token, }
}

///|
/// Open a client, server or bidirectional stream; `handler` receives what
/// the server sends. The stream ends with the context that opened it, so
/// open long-lived ones from a root context callback such as `on_tick`.
pub fn open_grpc_stream(
  upstream : String,
  service : String,
  rpc : String,
  metadata~ : Array[(String, String)] = [],
  handler : &GrpcStreamHandler,
) -> GrpcStream raise HostError {
  guard upstream != "" else { raise HostError("open_grpc_stream", BadArgument) }
  let (st, token) = host().grpc_stream(
    upstream,
    service,
    rpc,
    serialize_map(metadata),
  )
  check("open_grpc_stream", st)
  grpc_streams[token] = { origin: Origin::current(), handler, }
  { token, }
}

///|
/// Abandon the call; its callback will not run. Raises
/// `HostError(_, NotFound)` if it has already finished.
pub fn GrpcCall::cancel(self : GrpcCall) -> Unit raise HostError {
  grpc_calls.remove(self.token)
  check("GrpcCall::cancel", host().grpc_cancel(self.token))
}

///|
/// Send one serialized message; `end_of_stream` also closes our side.
pub fn GrpcStream::send(
  self : GrpcStream,
  message : Bytes,
  end_of_stream~ : Bool = false,
) -> Unit raise HostError {
  check(
    "GrpcStream::send",
    host().grpc_send(self.token, message, end_of_stream),
  )
}

///|
/// Close our side. The server may still send messages, and `on_close` runs
/// when it is done.
pub fn GrpcStream::close(self : GrpcStream) -> Unit raise HostError {
  check("GrpcStream::close", host().grpc_close(self.token))
}

///|
/// Reset the stream; no further callback runs.
///
/// Envoy frees the stream at once, even while it is still handing over
/// messages that arrived together. Inside `on_message`, prefer `close`.
pub fn GrpcStream::cancel(self : GrpcStream) -> Unit raise HostError {
  grpc_streams.remove(self.token)
  check("GrpcStream::cancel", host().grpc_cancel(self.token))
}

///|
/// Number of unary gRPC calls and open gRPC streams (useful in tests).
pub fn pending_grpc() -> Int32 {
  grpc_calls.length() + grpc_streams.length()
}

///|
/// Drop what a deleted context had in flight. The host cancels a root
/// context's calls itself.
fn forget_grpc(owner : Int32, cancel~ : Bool) -> Unit {
  if grpc_calls.is_empty() && grpc_streams.is_empty() {
    return
  }
  let tokens = []
  for token, c in grpc_calls {
    if c.origin.owner == owner {
      tokens.push(token)
    }
  }
  for token, s in grpc_streams {
    if s.origin.owner == owner {
      tokens.push(token)
    }
  }
  for token in tokens {
    grpc_calls.remove(token)
    grpc_streams.remove(token)
    if cancel {
      let _ = host().grpc_cancel(token)
    }
  }
}

///|
fn read_grpc_message(size : Int32) -> Bytes raise HostError {
  if size > 0 {
    get_buffer(GrpcReceiveBuffer, size~)
  } else {
    b""
  }
}

///|
fn grpc_status_message() -> String {
  match host().get_grpc_status() {
    (Ok, _, message) => @utf8.decode_lossy(message)
    _ => ""
  }
}

///|
/// `proxy_on_grpc_receive_initial_metadata`.
pub fn abi_on_grpc_receive_initial_metadata(
  root_id : Int32,
  token : Int32,
  num_elements : Int32,
) -> Unit {
  guard grpc_streams.get(token) is Some(s) else { return }
  s.origin.run(root_id, "gRPC on_initial_metadata", fn() raise {
    let metadata = if num_elements > 0 {
      get_header_map(GrpcReceiveInitialMetadata)
    } else {
      []
    }
    s.handler.on_initial_metadata({ token, }, metadata)
  })
}

///|
/// `proxy_on_grpc_receive`: the reply of a unary call or a stream message.
pub fn abi_on_grpc_receive(
  root_id : Int32,
  token : Int32,
  message_size : Int32,
) -> Unit {
  if grpc_calls.get(token) is Some(c) {
    grpc_calls.remove(token)
    c.origin.run(root_id, "gRPC call callback", fn() raise {
      let message = read_grpc_message(message_size)
      (c.callback)({ status_code: 0, status_message: "", message, })
    })
  } else if grpc_streams.get(token) is Some(s) {
    s.origin.run(root_id, "gRPC on_message", fn() raise {
      s.handler.on_message({ token, }, read_grpc_message(message_size))
    })
  }
}

///|
/// `proxy_on_grpc_receive_trailing_metadata`.
pub fn abi_on_grpc_receive_trailing_metadata(
  root_id : Int32,
  token : Int32,
  num_elements : Int32,
) -> Unit {
  guard grpc_streams.get(token) is Some(s) else { return }
  s.origin.run(root_id, "gRPC on_trailing_metadata", fn() raise {
    let metadata = if num_elements > 0 {
      get_header_map(GrpcReceiveTrailingMetadata)
    } else {
      []
    }
    s.handler.on_trailing_metadata({ token, }, metadata)
  })
}

///|
/// `proxy_on_grpc_close`: a unary call failed, or the server closed a stream.
pub fn abi_on_grpc_close(
  root_id : Int32,
  token : Int32,
  status_code : Int32,
) -> Unit {
  if grpc_calls.get(token) is Some(c) {
    grpc_calls.remove(token)
    c.origin.run(root_id, "gRPC call callback", fn() raise {
      (c.callback)({
        status_code,
        status_message: grpc_status_message(),
        message: b"",
      })
    })
  } else if grpc_streams.get(token) is Some(s) {
    grpc_streams.remove(token)
    s.origin.run(root_id, "gRPC on_close", fn() raise {
      s.handler.on_close(status_code, grpc_status_message())
    })
    // Envoy keeps the stream's record until our side is closed as well.
    let _ = host().grpc_close(token)
  }
}
