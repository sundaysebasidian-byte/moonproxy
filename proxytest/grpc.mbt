///|
/// gRPC and foreign functions of the emulator, after Envoy's
/// `Context::grpcCall` / `grpcStream` / `grpcSend` / `grpcClose` /
/// `grpcCancel` and proxy-wasm-cpp-host's `call_foreign_function`.

///|
/// A unary gRPC call waiting for `call_on_grpc_call_response`.
#derive(Debug, Eq)
pub struct GrpcCallRecord {
  token : Int32
  upstream : String
  service : String
  rpc : String
  metadata : Array[(String, String)]
  message : Bytes
  timeout_ms : Int32
}

///|
/// A gRPC stream the host still keeps a record of.
#derive(Debug, Eq)
pub struct GrpcStreamRecord {
  token : Int32
  upstream : String
  service : String
  rpc : String
  metadata : Array[(String, String)]
  /// Messages the plugin has sent, oldest first.
  sent : Array[Bytes]
  /// The plugin closed its side.
  local_closed : Bool
}

///|
priv struct StreamState {
  record : GrpcStreamRecord
  sent : Array[Bytes]
  mut local_closed : Bool
  mut remote_closed : Bool
}

///|
/// Envoy reports an unknown cluster as `ParseFailure` here: it first tries
/// to read the name as a serialized `GrpcService` message.
fn HostEmulator::grpc_target(
  self : HostEmulator,
  upstream : String,
  metadata : Bytes,
) -> Result[Array[(String, String)], @moonproxy.Status] {
  if self.clusters.length() > 0 && !self.clusters.contains(upstream) {
    return Err(ParseFailure)
  }
  let pairs = @moonproxy.deserialize_map(metadata) catch {
    _ => return Err(ParseFailure)
  }
  Ok(lower_pairs(pairs))
}

///|
fn HostEmulator::take_token(self : HostEmulator) -> Int32 {
  let token = self.next_token
  self.next_token += 1
  token
}

///|
impl @moonproxy.Host for HostEmulator with fn grpc_call(
  self,
  upstream,
  service,
  rpc,
  metadata,
  message,
  timeout_ms,
) {
  match self.grpc_target(upstream, metadata) {
    Err(st) => (st, 0)
    Ok(metadata) => {
      let token = self.take_token()
      self.grpc_calls[token] = {
        token,
        upstream,
        service,
        rpc,
        metadata,
        message,
        timeout_ms,
      }
      (Ok, token)
    }
  }
}

///|
impl @moonproxy.Host for HostEmulator with fn grpc_stream(
  self,
  upstream,
  service,
  rpc,
  metadata,
) {
  match self.grpc_target(upstream, metadata) {
    Err(st) => (st, 0)
    Ok(metadata) => {
      let token = self.take_token()
      self.grpc_streams[token] = {
        record: {
          token,
          upstream,
          service,
          rpc,
          metadata,
          sent: [],
          local_closed: false,
        },
        sent: [],
        local_closed: false,
        remote_closed: false,
      }
      (Ok, token)
    }
  }
}

///|
impl @moonproxy.Host for HostEmulator with fn grpc_send(
  self,
  token,
  message,
  end_of_stream,
) {
  // Only streams can be sent to; a unary call carries its message already.
  if self.grpc_calls.contains(token) {
    return BadArgument
  }
  guard self.grpc_streams.get(token) is Some(s) else { return NotFound }
  // Envoy silently drops a message sent after the server closed.
  if !s.remote_closed {
    s.sent.push(message)
    if end_of_stream {
      s.local_closed = true
    }
  }
  Ok
}

///|
impl @moonproxy.Host for HostEmulator with fn grpc_close(self, token) {
  if self.grpc_calls.contains(token) {
    self.grpc_calls.remove(token)
    return Ok
  }
  guard self.grpc_streams.get(token) is Some(s) else { return NotFound }
  if s.remote_closed {
    self.grpc_streams.remove(token)
  } else {
    s.local_closed = true
  }
  Ok
}

///|
impl @moonproxy.Host for HostEmulator with fn grpc_cancel(self, token) {
  guard self.grpc_calls.contains(token) || self.grpc_streams.contains(token) else {
    return NotFound
  }
  self.grpc_calls.remove(token)
  self.grpc_streams.remove(token)
  Ok
}

///|
impl @moonproxy.Host for HostEmulator with fn get_grpc_status(self) {
  (Ok, self.grpc_status.0, @utf8.encode(self.grpc_status.1))
}

///|
impl @moonproxy.Host for HostEmulator with fn call_foreign_function(
  self,
  name,
  arguments,
) {
  match self.foreign_functions.get(name) {
    Some(f) => f(arguments)
    None => (NotFound, b"")
  }
}

// ---- driving --------------------------------------------------------------

///|
/// Finish a unary gRPC call. `status_code` 0 delivers `message`; any other
/// status is a failure (a timeout is 4, an unreachable upstream 14).
pub fn HostEmulator::call_on_grpc_call_response(
  self : HostEmulator,
  token : Int32,
  message : Bytes,
  status_code~ : Int32 = 0,
  status_message~ : String = "",
) -> Unit {
  guard self.grpc_calls.contains(token) else {
    abort("proxytest: no pending gRPC call \{token}")
  }
  self.grpc_calls.remove(token)
  if status_code == 0 {
    self.receive_grpc(token, message)
  } else {
    self.close_grpc(token, status_code, status_message)
  }
}

///|
fn HostEmulator::open_stream(self : HostEmulator, token : Int32) -> StreamState {
  match self.grpc_streams.get(token) {
    Some(s) if !s.remote_closed => s
    _ => abort("proxytest: no open gRPC stream \{token}")
  }
}

///|
/// Deliver one message from the server of a gRPC stream.
pub fn HostEmulator::call_on_grpc_stream_message(
  self : HostEmulator,
  token : Int32,
  message : Bytes,
) -> Unit {
  let _ = self.open_stream(token)
  self.receive_grpc(token, message)
}

///|
pub fn HostEmulator::call_on_grpc_stream_initial_metadata(
  self : HostEmulator,
  token : Int32,
  metadata : Array[(String, String)],
) -> Unit {
  let _ = self.open_stream(token)
  self.grpc_metadata = Some(lower_pairs(metadata))
  self.active = self.root_id
  @moonproxy.abi_on_grpc_receive_initial_metadata(
    self.root_id,
    token,
    metadata.length(),
  )
  self.grpc_metadata = None
  self.settle()
}

///|
pub fn HostEmulator::call_on_grpc_stream_trailing_metadata(
  self : HostEmulator,
  token : Int32,
  metadata : Array[(String, String)],
) -> Unit {
  let _ = self.open_stream(token)
  self.grpc_metadata = Some(lower_pairs(metadata))
  self.active = self.root_id
  @moonproxy.abi_on_grpc_receive_trailing_metadata(
    self.root_id,
    token,
    metadata.length(),
  )
  self.grpc_metadata = None
  self.settle()
}

///|
/// The server ends the stream, or it breaks, with this gRPC status.
pub fn HostEmulator::call_on_grpc_stream_close(
  self : HostEmulator,
  token : Int32,
  status_code~ : Int32 = 0,
  status_message~ : String = "",
) -> Unit {
  let s = self.open_stream(token)
  s.remote_closed = true
  self.close_grpc(token, status_code, status_message)
  if s.local_closed {
    self.grpc_streams.remove(token)
  }
}

///|
fn HostEmulator::receive_grpc(
  self : HostEmulator,
  token : Int32,
  message : Bytes,
) -> Unit {
  self.grpc_message = Some(message)
  self.active = self.root_id
  @moonproxy.abi_on_grpc_receive(self.root_id, token, message.length())
  self.grpc_message = None
  self.settle()
}

///|
fn HostEmulator::close_grpc(
  self : HostEmulator,
  token : Int32,
  status_code : Int32,
  status_message : String,
) -> Unit {
  self.grpc_status = (status_code, status_message)
  self.active = self.root_id
  @moonproxy.abi_on_grpc_close(self.root_id, token, status_code)
  // Envoy keeps the code and clears the message after the callback.
  self.grpc_status = (status_code, "")
  self.settle()
}

///|
/// Provide the foreign function `name`. Without it the plugin's call fails
/// with `NotFound`, as on a host that does not have the function.
pub fn HostEmulator::define_foreign_function(
  self : HostEmulator,
  name : String,
  f : (Bytes) -> (@moonproxy.Status, Bytes),
) -> Unit {
  self.foreign_functions[name] = f
}

///|
/// Call the plugin's `on_foreign_function`.
pub fn HostEmulator::call_on_foreign_function(
  self : HostEmulator,
  function_id : Int32,
  arguments : Bytes,
) -> Unit {
  self.foreign_arguments = Some(arguments)
  self.active = self.root_id
  @moonproxy.abi_on_foreign_function(
    self.root_id,
    function_id,
    arguments.length(),
  )
  self.foreign_arguments = None
  self.settle()
}

// ---- inspection -------------------------------------------------------------

///|
/// Unary gRPC calls sent and not yet answered, in token order.
pub fn HostEmulator::grpc_calls(self : HostEmulator) -> Array[GrpcCallRecord] {
  let out = self.grpc_calls.values().collect()
  out.sort_by_key(fn(c) { c.token })
  out
}

///|
/// gRPC streams the host still keeps, in token order. One the server closed
/// stays here until the plugin's side is closed too, as in Envoy.
pub fn HostEmulator::grpc_streams(
  self : HostEmulator,
) -> Array[GrpcStreamRecord] {
  let out = self.grpc_streams
    .values()
    .map(fn(s) {
      { ..s.record, sent: s.sent.copy(), local_closed: s.local_closed, }
    })
    .collect()
  out.sort_by_key(fn(s) { s.token })
  out
}

///|
pub extend GrpcCallRecord with Debug::{to_repr}

///|
pub extend GrpcCallRecord with Eq::{equal, not_equal}

///|
pub extend GrpcStreamRecord with Debug::{to_repr}

///|
pub extend GrpcStreamRecord with Eq::{equal, not_equal}
