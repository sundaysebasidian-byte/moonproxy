///|
/// Smallest useful plugin: tag every response and log only the method and path (never the query string).
///
/// Plugin configuration (optional): `{"header": "x-powered-by", "value": "moonbit"}`

///|
priv struct HeadersRoot {
  mut name : String
  mut value : String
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
  self.value = value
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
  let verb = @moonproxy.get_request_header(":method").unwrap_or("-")
  let path = @moonproxy.get_request_header(":path").unwrap_or("-")
  let route = match path.split_once("?") {
    Some((base, _)) => base
    None => path.clamped_view()
  }
  @moonproxy.log_info("\{verb} \{route}")
  Continue
}

///|
impl @moonproxy.HttpContext for HeadersStream with fn on_response_headers(
  self,
  _,
  _,
) {
  @moonproxy.replace_response_header(self.root.name, self.root.value)
  Continue
}

///|
fn init {
  @moonproxy.set_root_context(fn(_) {
    HeadersRoot::{ name: "x-powered-by", value: "moonproxy", }
  })
}
