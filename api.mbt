///|
/// High-level plugin API. Every function acts on the context whose callback
/// is running (the "effective context" of the host).

///|
const MAX_SIZE : Int32 = 0x7fffffff

///|
fn check(op : String, st : Status) -> Unit raise HostError {
  if st != Ok {
    raise HostError(op, st)
  }
}

// ---- logging ------------------------------------------------------------

///|
pub fn log(level : LogLevel, msg : String) -> Unit {
  let _ = host().log(level, msg)
}

///|
/// Like `log`, but the message is already UTF-8. Cheaper than `log` when it is
/// put together from values read with `get_header_bytes`.
pub fn log_bytes(level : LogLevel, msg : Bytes) -> Unit {
  let _ = host().log_bytes(level, msg)
}

///|
pub fn log_trace(msg : String) -> Unit {
  log(Trace, msg)
}

///|
pub fn log_debug(msg : String) -> Unit {
  log(Debug, msg)
}

///|
pub fn log_info(msg : String) -> Unit {
  log(Info, msg)
}

///|
pub fn log_warn(msg : String) -> Unit {
  log(Warn, msg)
}

///|
pub fn log_error(msg : String) -> Unit {
  log(Error, msg)
}

///|
pub fn log_critical(msg : String) -> Unit {
  log(Critical, msg)
}

///|
/// The host's current log level; skip building expensive messages below it.
pub fn log_level() -> LogLevel {
  host().get_log_level()
}

// ---- time and timers ----------------------------------------------------

///|
/// Wall-clock time in nanoseconds since the Unix epoch.
pub fn current_time_nanos() -> Int64 {
  host().get_current_time_nanos()
}

///|
/// Call `RootContext::on_tick` every `ms` milliseconds (0 disables it).
pub fn set_tick_period_ms(ms : Int32) -> Unit raise HostError {
  guard ms >= 0 else { raise HostError("set_tick_period_ms", BadArgument) }
  check("set_tick_period_ms", host().set_tick_period_ms(ms))
}

// ---- configuration ------------------------------------------------------

///|
fn get_buffer_or_empty(
  op : String,
  kind : BufferType,
  start : Int32,
  size : Int32,
) -> Bytes raise HostError {
  let (st, data) = host().get_buffer(kind, start, size)
  match st {
    Ok => data
    NotFound | Empty => b""
    _ => raise HostError(op, st)
  }
}

///|
/// Raw bytes of the `vm_config.configuration` field.
pub fn get_vm_configuration() -> Bytes raise HostError {
  get_buffer_or_empty("get_vm_configuration", VmConfiguration, 0, MAX_SIZE)
}

///|
/// Raw bytes of the plugin `configuration` field (empty when none is set).
///
/// Envoy hands the plugin configuration out only while the plugin is being
/// configured or started; anywhere else this raises
/// `HostError(_, NotFound)` instead of quietly returning an empty
/// configuration. moonproxy serves it only in `on_plugin_start` (slightly
/// stricter than Envoy, which also serves it during `on_vm_start`), so that
/// plugins behave the same on every host. Parse it there and keep the
/// result.
pub fn get_plugin_configuration() -> Bytes raise HostError {
  if !configuring.val {
    raise HostError("get_plugin_configuration", NotFound)
  }
  get_buffer_or_empty(
    "get_plugin_configuration",
    PluginConfiguration,
    0,
    MAX_SIZE,
  )
}

// ---- buffers ------------------------------------------------------------

///|
/// Read `size` bytes starting at `start` from a buffer.
pub fn get_buffer(
  kind : BufferType,
  start~ : Int32 = 0,
  size~ : Int32 = MAX_SIZE,
) -> Bytes raise HostError {
  guard start >= 0 && size >= 0 else {
    raise HostError("get_buffer", BadArgument)
  }
  get_buffer_or_empty("get_buffer", kind, start, size)
}

///|
/// Overwrite a buffer region with the host's semantics: `start == 0`
/// drains `size` bytes and prepends `data`; `start >= length` appends.
pub fn set_buffer(
  kind : BufferType,
  start : Int32,
  size : Int32,
  data : Bytes,
) -> Unit raise HostError {
  guard start >= 0 && size >= 0 else {
    raise HostError("set_buffer", BadArgument)
  }
  check("set_buffer", host().set_buffer(kind, start, size, data))
}

///|
pub fn get_request_body() -> Bytes raise HostError {
  get_buffer(HttpRequestBody)
}

///|
/// Replace the whole buffered request body.
pub fn replace_request_body(body : Bytes) -> Unit raise HostError {
  set_buffer(HttpRequestBody, 0, MAX_SIZE, body)
}

///|
pub fn append_request_body(data : Bytes) -> Unit raise HostError {
  set_buffer(HttpRequestBody, MAX_SIZE, 0, data)
}

///|
pub fn prepend_request_body(data : Bytes) -> Unit raise HostError {
  set_buffer(HttpRequestBody, 0, 0, data)
}

///|
pub fn get_response_body() -> Bytes raise HostError {
  get_buffer(HttpResponseBody)
}

///|
/// Replace the whole buffered response body.
pub fn replace_response_body(body : Bytes) -> Unit raise HostError {
  set_buffer(HttpResponseBody, 0, MAX_SIZE, body)
}

///|
pub fn append_response_body(data : Bytes) -> Unit raise HostError {
  set_buffer(HttpResponseBody, MAX_SIZE, 0, data)
}

///|
pub fn prepend_response_body(data : Bytes) -> Unit raise HostError {
  set_buffer(HttpResponseBody, 0, 0, data)
}

///|
pub fn get_downstream_data() -> Bytes raise HostError {
  get_buffer(DownstreamData)
}

///|
pub fn replace_downstream_data(data : Bytes) -> Unit raise HostError {
  set_buffer(DownstreamData, 0, MAX_SIZE, data)
}

///|
pub fn get_upstream_data() -> Bytes raise HostError {
  get_buffer(UpstreamData)
}

///|
pub fn replace_upstream_data(data : Bytes) -> Unit raise HostError {
  set_buffer(UpstreamData, 0, MAX_SIZE, data)
}

// ---- header maps --------------------------------------------------------

///|
/// All pairs of a header map, in host order (duplicates preserved).
pub fn get_header_map(
  kind : MapType,
) -> Array[(String, String)] raise HostError {
  let (st, data) = host().get_map_pairs(kind)
  match st {
    Ok => deserialize_map(data)
    NotFound => []
    _ => raise HostError("get_header_map", st)
  }
}

///|
/// Replace a whole header map.
pub fn set_header_map(
  kind : MapType,
  pairs : Array[(String, String)],
) -> Unit raise HostError {
  check("set_header_map", host().set_map_pairs(kind, serialize_map(pairs)))
}

///|
/// Value of one header (`None` if absent). Envoy returns only the first
/// value of a repeated header; use `get_header_map` to see all of them.
pub fn get_header(kind : MapType, name : String) -> String? raise HostError {
  let (st, data) = host().get_map_value(kind, name)
  match st {
    Ok => Some(@utf8.decode_lossy(data))
    NotFound => None
    _ => raise HostError("get_header", st)
  }
}

///|
/// Like `get_header`, but returns the value exactly as the host holds it.
/// Header values may contain bytes that are not UTF-8 (`obs-text` in
/// RFC 9110); `get_header` replaces those with U+FFFD.
pub fn get_header_bytes(
  kind : MapType,
  name : String,
) -> Bytes? raise HostError {
  let (st, data) = host().get_map_value(kind, name)
  match st {
    Ok => Some(data)
    NotFound => None
    _ => raise HostError("get_header_bytes", st)
  }
}

///|
/// Like `get_header_map`, but keeps names and values as raw bytes, so a
/// map read here and written back with `set_header_map_bytes` is unchanged.
pub fn get_header_map_bytes(
  kind : MapType,
) -> Array[(Bytes, Bytes)] raise HostError {
  let (st, data) = host().get_map_pairs(kind)
  match st {
    Ok => deserialize_map_bytes(data)
    NotFound => []
    _ => raise HostError("get_header_map_bytes", st)
  }
}

///|
/// Like `set_header_map`, but writes names and values as raw bytes.
pub fn set_header_map_bytes(
  kind : MapType,
  pairs : Array[(Bytes, Bytes)],
) -> Unit raise HostError {
  let data = serialize_map_bytes(pairs)
  check("set_header_map_bytes", host().set_map_pairs(kind, data))
}

///|
/// Set a header, replacing any existing values.
pub fn replace_header(
  kind : MapType,
  name : String,
  value : String,
) -> Unit raise HostError {
  check("replace_header", host().replace_map_value(kind, name, value))
}

///|
/// Like `replace_header`, but writes the value exactly as given.
pub fn replace_header_bytes(
  kind : MapType,
  name : String,
  value : Bytes,
) -> Unit raise HostError {
  check(
    "replace_header_bytes",
    host().replace_map_value_bytes(kind, name, value),
  )
}

///|
/// Add a header value, keeping existing ones.
pub fn add_header(
  kind : MapType,
  name : String,
  value : String,
) -> Unit raise HostError {
  check("add_header", host().add_map_value(kind, name, value))
}

///|
/// Like `add_header`, but writes the value exactly as given.
pub fn add_header_bytes(
  kind : MapType,
  name : String,
  value : Bytes,
) -> Unit raise HostError {
  check("add_header_bytes", host().add_map_value_bytes(kind, name, value))
}

///|
pub fn remove_header(kind : MapType, name : String) -> Unit raise HostError {
  check("remove_header", host().remove_map_value(kind, name))
}

///|
pub fn get_request_headers() -> Array[(String, String)] raise HostError {
  get_header_map(HttpRequestHeaders)
}

///|
pub fn set_request_headers(
  pairs : Array[(String, String)],
) -> Unit raise HostError {
  set_header_map(HttpRequestHeaders, pairs)
}

///|
pub fn get_request_header(name : String) -> String? raise HostError {
  get_header(HttpRequestHeaders, name)
}

///|
pub fn replace_request_header(
  name : String,
  value : String,
) -> Unit raise HostError {
  replace_header(HttpRequestHeaders, name, value)
}

///|
pub fn add_request_header(
  name : String,
  value : String,
) -> Unit raise HostError {
  add_header(HttpRequestHeaders, name, value)
}

///|
pub fn remove_request_header(name : String) -> Unit raise HostError {
  remove_header(HttpRequestHeaders, name)
}

///|
pub fn get_response_headers() -> Array[(String, String)] raise HostError {
  get_header_map(HttpResponseHeaders)
}

///|
pub fn set_response_headers(
  pairs : Array[(String, String)],
) -> Unit raise HostError {
  set_header_map(HttpResponseHeaders, pairs)
}

///|
pub fn get_response_header(name : String) -> String? raise HostError {
  get_header(HttpResponseHeaders, name)
}

///|
pub fn replace_response_header(
  name : String,
  value : String,
) -> Unit raise HostError {
  replace_header(HttpResponseHeaders, name, value)
}

///|
pub fn add_response_header(
  name : String,
  value : String,
) -> Unit raise HostError {
  add_header(HttpResponseHeaders, name, value)
}

///|
pub fn remove_response_header(name : String) -> Unit raise HostError {
  remove_header(HttpResponseHeaders, name)
}

///|
pub fn get_request_trailers() -> Array[(String, String)] raise HostError {
  get_header_map(HttpRequestTrailers)
}

///|
pub fn get_response_trailers() -> Array[(String, String)] raise HostError {
  get_header_map(HttpResponseTrailers)
}

///|
pub fn set_request_trailers(
  pairs : Array[(String, String)],
) -> Unit raise HostError {
  set_header_map(HttpRequestTrailers, pairs)
}

///|
pub fn set_response_trailers(
  pairs : Array[(String, String)],
) -> Unit raise HostError {
  set_header_map(HttpResponseTrailers, pairs)
}

///|
pub fn replace_request_trailer(
  name : String,
  value : String,
) -> Unit raise HostError {
  replace_header(HttpRequestTrailers, name, value)
}

///|
pub fn replace_response_trailer(
  name : String,
  value : String,
) -> Unit raise HostError {
  replace_header(HttpResponseTrailers, name, value)
}

// ---- stream control -----------------------------------------------------

///|
/// Resume a request paused by returning `Pause`.
pub fn resume_http_request() -> Unit raise HostError {
  check("resume_http_request", host().continue_stream(Request))
}

///|
/// Resume a response paused by returning `Pause`.
pub fn resume_http_response() -> Unit raise HostError {
  check("resume_http_response", host().continue_stream(Response))
}

///|
pub fn resume_downstream() -> Unit raise HostError {
  check("resume_downstream", host().continue_stream(Downstream))
}

///|
pub fn resume_upstream() -> Unit raise HostError {
  check("resume_upstream", host().continue_stream(Upstream))
}

///|
/// Reset the current HTTP stream (Envoy `resetStream`): the client sees the
/// connection or HTTP/2 stream aborted. The fallback when a response is
/// already on its way and a local response is no longer possible.
pub fn reset_http_stream() -> Unit raise HostError {
  check("reset_http_stream", host().close_stream(Response))
}

///|
pub fn close_downstream() -> Unit raise HostError {
  check("close_downstream", host().close_stream(Downstream))
}

///|
pub fn close_upstream() -> Unit raise HostError {
  check("close_upstream", host().close_stream(Upstream))
}

///|
/// Answer the request directly without contacting the upstream. Return
/// `Pause` from the current callback afterwards.
pub fn send_http_response(
  status_code : Int32,
  headers : Array[(String, String)],
  body : Bytes,
  details~ : String = "",
  grpc_status~ : Int32 = -1,
) -> Unit raise HostError {
  check(
    "send_http_response",
    host().send_local_response(
      status_code,
      details,
      body,
      serialize_map(headers),
      grpc_status,
    ),
  )
}

// ---- HTTP callouts --------------------------------------------------------

///|
/// The response to an HTTP callout, read eagerly before the callback runs.
pub(all) struct HttpCallResponse {
  status_code : Int32
  headers : Array[(String, String)]
  body : Bytes
  trailers : Array[(String, String)]
}

///|
/// First matching response header, comparing names without ASCII case.
pub fn HttpCallResponse::header(
  self : HttpCallResponse,
  name : String,
) -> String? {
  for pair in self.headers {
    if pair.0.equal_ignore_ascii_case(name) {
      return Some(pair.1)
    }
  }
  None
}

///|
/// All matching response header values in wire order, without joining or
/// splitting values on commas. Use this for repeated fields such as Set-Cookie.
/// Returns an empty array when the field is absent.
pub fn HttpCallResponse::header_values(
  self : HttpCallResponse,
  name : String,
) -> Array[String] {
  let values = []
  for pair in self.headers {
    if pair.0.equal_ignore_ascii_case(name) {
      values.push(pair.1)
    }
  }
  values
}

///|
fn parse_status(s : String) -> Int32 {
  guard s.length() == 3 else { return 0 }
  let mut n = 0
  for c in s {
    guard c >= '0' && c <= '9' else { return 0 }
    n = n * 10 + (c.to_int() - '0'.to_int())
  }
  if n >= 100 && n <= 599 {
    n
  } else {
    0
  }
}

///|
fn read_http_call_response(
  body_size : Int32,
  num_trailers : Int32,
) -> HttpCallResponse? raise HostError {
  let headers = get_header_map(HttpCallResponseHeaders)
  let mut status_code = 0
  for pair in headers {
    if pair.0 == ":status" {
      status_code = parse_status(pair.1)
      break
    }
  }
  let body = if body_size > 0 {
    get_buffer(HttpCallResponseBody, size=body_size)
  } else {
    b""
  }
  let trailers = if num_trailers > 0 {
    get_header_map(HttpCallResponseTrailers)
  } else {
    []
  }
  Some({ status_code, headers, body, trailers, })
}

///|
/// Send an HTTP request to the Envoy cluster `upstream`. `headers` must
/// contain `:method`, `:path` and `:authority`.
///
/// `callback` runs when the call finishes: `Some(response)` on a reply,
/// `None` when it timed out or the upstream could not be reached. Inside the
/// callback, follow-up calls (`resume_http_request`, `send_http_response`,
/// header edits) act on the stream that issued the callout. If the callback
/// raises, the root context's `error_policy` decides whether that paused
/// stream is resumed or rejected. Returns the callout token.
pub fn dispatch_http_call(
  upstream : String,
  headers : Array[(String, String)],
  body~ : Bytes = b"",
  trailers~ : Array[(String, String)] = [],
  timeout_ms~ : Int32 = 5000,
  callback : (HttpCallResponse?) -> Unit raise,
) -> Int32 raise HostError {
  guard timeout_ms >= 0 else {
    raise HostError("dispatch_http_call", BadArgument)
  }
  let (st, token) = host().http_call(
    upstream,
    serialize_map(headers),
    body,
    serialize_map(trailers),
    timeout_ms,
  )
  check("dispatch_http_call", st)
  register_callout(token, callback)
  token
}

// ---- properties -------------------------------------------------------

///|
// Property path segments are NUL-delimited on the wire. A NUL inside a
// segment cannot be represented without changing which property is named.
fn checked_property_path(
  op : String,
  path : Array[String],
) -> Bytes raise HostError {
  for segment in path {
    if segment.contains_char('\u{0}') {
      raise HostError(op, BadArgument)
    }
  }
  serialize_path(path)
}

///|
/// Read a host property such as `["request", "path"]` or
/// `["source", "address"]`. `None` if the property does not exist.
pub fn get_property(path : Array[String]) -> Bytes? raise HostError {
  let (st, data) = host().get_property(
    checked_property_path("get_property", path),
  )
  match st {
    Ok => Some(data)
    NotFound => None
    _ => raise HostError("get_property", st)
  }
}

///|
/// Read a property and decode it as UTF-8 text.
pub fn get_property_string(path : Array[String]) -> String? raise HostError {
  get_property(path).map(fn(b) { @utf8.decode_lossy(b) })
}

///|
pub fn set_property(
  path : Array[String],
  value : Bytes,
) -> Unit raise HostError {
  check(
    "set_property",
    host().set_property(checked_property_path("set_property", path), value),
  )
}

// ---- shared data (per-VM key/value store with CAS) ----------------------

///|
/// Value and CAS version of a shared-data key, `None` if unset.
pub fn get_shared_data(key : String) -> (Bytes, Int32)? raise HostError {
  let (st, data, cas) = host().get_shared_data(key)
  match st {
    Ok => Some((data, cas))
    NotFound => None
    _ => raise HostError("get_shared_data", st)
  }
}

///|
/// Store a value. With `cas != 0` the write only succeeds if the key is
/// still at that version; otherwise it raises `HostError(_, CasMismatch)`.
pub fn set_shared_data(
  key : String,
  value : Bytes,
  cas~ : Int32 = 0,
) -> Unit raise HostError {
  check("set_shared_data", host().set_shared_data(key, value, cas))
}

// ---- shared queues ------------------------------------------------------

///|
pub fn register_shared_queue(name : String) -> Int32 raise HostError {
  let (st, id) = host().register_shared_queue(name)
  check("register_shared_queue", st)
  id
}

///|
pub fn resolve_shared_queue(
  vm_id : String,
  name : String,
) -> Int32 raise HostError {
  let (st, id) = host().resolve_shared_queue(vm_id, name)
  check("resolve_shared_queue", st)
  id
}

///|
pub fn enqueue_shared_queue(
  queue_id : Int32,
  data : Bytes,
) -> Unit raise HostError {
  check("enqueue_shared_queue", host().enqueue_shared_queue(queue_id, data))
}

///|
/// Next item of a queue, `None` when it is empty.
pub fn dequeue_shared_queue(queue_id : Int32) -> Bytes? raise HostError {
  let (st, data) = host().dequeue_shared_queue(queue_id)
  match st {
    Ok => Some(data)
    Empty => None
    _ => raise HostError("dequeue_shared_queue", st)
  }
}

// ---- foreign functions --------------------------------------------------

///|
/// Call a function the host registered under `name` and return its result.
/// Raises `HostError(_, NotFound)` when the host has no such function.
///
/// Envoy provides, among others, `compress` and `uncompress` (zlib format)
/// and `clear_route_cache`; other hosts have their own sets.
pub fn call_foreign_function(
  name : String,
  arguments : Bytes,
) -> Bytes raise HostError {
  let (st, result) = host().call_foreign_function(name, arguments)
  check("call_foreign_function", st)
  result
}

// ---- lifecycle ----------------------------------------------------------

///|
/// Signal that a plugin which returned `false` from `on_plugin_done` has
/// finished shutting down.
pub fn done() -> Unit raise HostError {
  check("done", host().done())
}
