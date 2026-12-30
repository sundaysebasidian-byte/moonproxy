///|
/// Turn traffic away while the backend reports itself unhealthy.
///
/// Each worker keeps one `grpc.health.v1.Health/Watch` stream open and
/// answers 503 while the last status is not `SERVING`. A request to
/// `check_path` asks the backend right now with a unary `Check` call.
///
/// Plugin configuration:
/// `{"cluster": "backend-grpc", "service": "shop.Orders",
///   "retry_ms": 1000, "check_path": "/healthz", "fail_open": false}`
///
/// Only `cluster` is required. `fail_open` decides what happens while no
/// status is known: before the first message and after the stream broke.

///|
const HEALTH = "grpc.health.v1.Health"

///|
priv struct Config {
  cluster : String
  service : String
  retry_ms : Int32
  check_path : String
  fail_open : Bool
}

///|
fn parse_config(raw : Bytes) -> Config? raise {
  guard @json.parse(@utf8.decode_lossy(raw)) is Object(o) else { return None }
  guard o.get("cluster") is Some(String(cluster)) && cluster != "" else {
    return None
  }
  let service = match o.get("service") {
    None => ""
    Some(String(s)) => s
    _ => return None
  }
  let retry_ms = match o.get("retry_ms") {
    None => 1000
    Some(Number(n, ..)) if n >= 10.0 && n <= 3600000.0 => n.to_int()
    _ => return None
  }
  let check_path = match o.get("check_path") {
    None => "/healthz"
    Some(String(s)) if s.has_prefix("/") => s
    _ => return None
  }
  let fail_open = match o.get("fail_open") {
    None | Some(False) => false
    Some(True) => true
    _ => return None
  }
  Some({ cluster, service, retry_ms, check_path, fail_open, })
}

///|
priv struct HealthRoot {
  mut config : Config?
  /// `None` while nothing is known about the backend.
  mut health : Health?
  mut watch : @moonproxy.GrpcStream?
}

///|
/// The stream is opened from the timer, not from here: Envoy also runs
/// `on_plugin_start` on its main thread, before clusters are ready.
impl @moonproxy.RootContext for HealthRoot with fn on_plugin_start(self, _) {
  guard parse_config(@moonproxy.get_plugin_configuration()) is Some(config) else {
    return false
  }
  self.config = Some(config)
  self.health = None
  if self.watch is Some(old) {
    self.watch = None
    old.cancel()
  }
  @moonproxy.set_tick_period_ms(config.retry_ms)
  true
}

///|
impl @moonproxy.RootContext for HealthRoot with fn on_tick(self) {
  guard self.watch is None && self.config is Some(config) else { return }
  let stream = @moonproxy.open_grpc_stream(config.cluster, HEALTH, "Watch", Watcher::{
    root: self,
  })
  self.watch = Some(stream)
  stream.send(encode_request(config.service), end_of_stream=true)
}

///|
impl @moonproxy.RootContext for HealthRoot with fn new_http_context(self, _) {
  Some(HealthStream::{ root: self, })
}

///|
impl @moonproxy.RootContext for HealthRoot with fn error_policy(_) {
  FailClosed
}

///|
priv struct Watcher {
  root : HealthRoot
}

///|
impl @moonproxy.GrpcStreamHandler for Watcher with fn on_message(
  self,
  _,
  message,
) {
  let health = decode_response(message)
  if self.root.health != Some(health) {
    @moonproxy.log_info("grpc_health: backend is \{health.name()}")
  }
  self.root.health = Some(health)
}

///|
impl @moonproxy.GrpcStreamHandler for Watcher with fn on_close(
  self,
  status_code,
  status_message,
) {
  @moonproxy.log_warn(
    "grpc_health: watch ended with status \{status_code} \{status_message}",
  )
  // The next tick opens a new stream.
  self.root.watch = None
  self.root.health = None
}

///|
priv struct HealthStream {
  root : HealthRoot
}

///|
impl @moonproxy.HttpContext for HealthStream with fn on_request_headers(
  self,
  _,
  _,
) {
  guard self.root.config is Some(config) else { return Continue }
  let path = @moonproxy.get_request_header(":path").unwrap_or("")
  if path == config.check_path {
    @moonproxy.dispatch_grpc_call(
      config.cluster,
      HEALTH,
      "Check",
      encode_request(config.service),
      timeout_ms=1000,
      reply_with_status,
    )
    |> ignore
    return Pause
  }
  let healthy = match self.root.health {
    Some(h) => h == Serving
    None => config.fail_open
  }
  if healthy {
    return Continue
  }
  @moonproxy.send_http_response(
    503,
    [("content-type", "text/plain"), ("retry-after", "1")],
    b"backend unhealthy",
  )
  Pause
}

///|
fn reply_with_status(r : @moonproxy.GrpcCallResponse) -> Unit raise {
  let headers = [("content-type", "application/json")]
  if r.is_ok() {
    let health = decode_response(r.message)
    let code = if health == Serving { 200 } else { 503 }
    let body = "{\"status\":\"\{health.name()}\"}"
    @moonproxy.send_http_response(code, headers, @utf8.encode(body))
  } else {
    let error : Json = {
      "grpc_status": ToJson::to_json(r.status_code),
      "message": ToJson::to_json(r.status_message),
    }
    @moonproxy.send_http_response(502, headers, @utf8.encode(error.stringify()))
  }
}

///|
fn init {
  @moonproxy.set_root_context(fn(_) {
    HealthRoot::{ config: None, health: None, watch: None, }
  })
}
