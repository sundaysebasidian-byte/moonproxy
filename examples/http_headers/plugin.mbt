///|
/// Smallest useful plugin: tag every response and log only the method and path (never the query string).
///
/// It runs on every request, so it works on bytes: nothing is converted to a
/// `String` and back.
///
/// Plugin configuration (optional): `{"header": "x-powered-by", "value": "moonbit"}`

///|
priv struct HeadersRoot {
  mut name : String
  mut value : Bytes
}

///|
impl @moonproxy.RootContext for HeadersRoot with fn on_plugin_start(self, _) {
  let raw = @moonproxy.get_plugin_configuration()
  let cfg = @json.parse(
    if raw.length() == 0 {
      "{}"
    } else {
      @utf8.decode_lossy(raw)
    },
  )
  guard cfg is Object(o) else { return false }
  let name = match o.get("header") {
    None => "x-powered-by"
    Some(String(h)) if h != "" => h.to_lower()
    _ => return false
  }
  let value = match o.get("value") {
    None => "moonproxy"
    Some(String(v)) => v
    _ => return false
  }
  self.name = name
  self.value = @utf8.encode(value)
  true
}

///|
impl @moonproxy.RootContext for HeadersRoot with fn new_http_context(self, _) {
  Some(HeadersStream::{ root: self, })
}

///|
priv struct HeadersStream {
  root : HeadersRoot
}

///|
impl @moonproxy.HttpContext for HeadersStream with fn on_request_headers(
  _,
  _,
  _,
) {
  let verb = @moonproxy.get_header_bytes(HttpRequestHeaders, ":method")
  let path = @moonproxy.get_header_bytes(HttpRequestHeaders, ":path")
  let path = path.unwrap_or(b"-")
  let end = path.find(b"?").unwrap_or(path.length())
  @moonproxy.log_bytes(
    Info,
    verb.unwrap_or(b"-") + b" " + path[:end].to_owned(),
  )
  Continue
}

///|
impl @moonproxy.HttpContext for HeadersStream with fn on_response_headers(
  self,
  _,
  _,
) {
  @moonproxy.replace_header_bytes(
    HttpResponseHeaders,
    self.root.name,
    self.root.value,
  )
  Continue
}

///|
fn init {
  @moonproxy.set_root_context(fn(_) {
    HeadersRoot::{ name: "x-powered-by", value: b"moonproxy", }
  })
}
