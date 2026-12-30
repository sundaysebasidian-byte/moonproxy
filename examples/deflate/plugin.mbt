///|
/// Compress text responses with Envoy's `compress` foreign function, for
/// clients that accept the `deflate` coding (zlib format, RFC 9110 §8.4.1.2).
///
/// Plugin configuration (optional): `{"content_types": ["text/", "application/json"]}`,
/// matched as prefixes of the response's `content-type`.
///
/// The whole body is buffered, so responses larger than Envoy's buffer limit
/// must not be sent through this plugin.

///|
priv struct DeflateRoot {
  mut content_types : Array[String]
}

///|
impl @moonproxy.RootContext for DeflateRoot with fn on_plugin_start(self, _) {
  let raw = @moonproxy.get_plugin_configuration()
  if raw.length() == 0 {
    return true
  }
  guard @json.parse(@utf8.decode_lossy(raw)) is Object(o) else { return false }
  match o.get("content_types") {
    None => return true
    Some(Array(items)) => {
      let types = []
      for item in items {
        guard item is String(s) && s != "" else { return false }
        types.push(s.to_lower())
      }
      self.content_types = types
      true
    }
    _ => false
  }
}

///|
impl @moonproxy.RootContext for DeflateRoot with fn new_http_context(self, _) {
  Some(DeflateStream::{ root: self, accepted: false, compress: false, })
}

///|
/// Once `content-encoding` has been announced, a body that could not be
/// compressed must not go out as if it were.
impl @moonproxy.RootContext for DeflateRoot with fn error_policy(_) {
  FailClosed
}

///|
priv struct DeflateStream {
  root : DeflateRoot
  mut accepted : Bool
  mut compress : Bool
}

///|
/// Whether an `accept-encoding` value allows `deflate` (`q=0` forbids it).
fn accepts_deflate(value : String) -> Bool {
  for item in value.to_lower().split(",") {
    let parts = item.split(";").map(fn(p) { p.trim().to_owned() }).collect()
    if parts[0] == "deflate" {
      for i in 1..<parts.length() {
        if parts[i] is ("q=0" | "q=0." | "q=0.0" | "q=0.00" | "q=0.000") {
          return false
        }
      }
      return true
    }
  }
  false
}

///|
impl @moonproxy.HttpContext for DeflateStream with fn on_request_headers(
  self,
  _,
  _,
) {
  // A HEAD response has no body, so its headers must stay as they are.
  let is_head = @moonproxy.get_request_header(":method") is Some("HEAD")
  self.accepted = !is_head &&
    @moonproxy.get_request_headers().any(fn(h) {
      h.0 == "accept-encoding" && accepts_deflate(h.1)
    })
  Continue
}

///|
fn DeflateStream::eligible(self : DeflateStream) -> Bool raise {
  let kind = @moonproxy.get_response_header("content-type")
    .unwrap_or("")
    .to_lower()
  guard self.root.content_types.any(fn(t) { kind.has_prefix(t) }) else {
    return false
  }
  // Server-sent events must not be held back, partial content must not be
  // re-encoded, and an encoded body is not compressed twice.
  if kind.has_prefix("text/event-stream") ||
    @moonproxy.get_response_header(":status") is Some("204" | "206" | "304") ||
    @moonproxy.get_response_header("content-encoding") is Some(_) {
    return false
  }
  !@moonproxy.get_response_header("cache-control")
  .unwrap_or("")
  .to_lower()
  .contains("no-transform")
}

///|
impl @moonproxy.HttpContext for DeflateStream with fn on_response_headers(
  self,
  _,
  end_of_stream,
) {
  if end_of_stream || !self.eligible() {
    return Continue
  }
  // Caches must know the choice depends on the request, compressed or not.
  @moonproxy.add_response_header("vary", "accept-encoding")
  if !self.accepted {
    return Continue
  }
  self.compress = true
  @moonproxy.remove_response_header("content-length")
  @moonproxy.remove_response_header("accept-ranges")
  @moonproxy.replace_response_header("content-encoding", "deflate")
  // The bytes change, so a strong validator would no longer be true.
  if @moonproxy.get_response_header("etag") is Some(tag) &&
    !tag.has_prefix("W/") {
    @moonproxy.replace_response_header("etag", "W/\{tag}")
  }
  Continue
}

///|
fn compress_body() -> Unit raise {
  let body = @moonproxy.get_response_body()
  @moonproxy.replace_response_body(
    @moonproxy.call_foreign_function("compress", body),
  )
}

///|
impl @moonproxy.HttpContext for DeflateStream with fn on_response_body(
  self,
  _,
  end_of_stream,
) {
  if !self.compress {
    return Continue
  }
  if !end_of_stream {
    return Pause
  }
  compress_body()
  Continue
}

///|
/// With trailers, no body chunk carries `end_of_stream`.
impl @moonproxy.HttpContext for DeflateStream with fn on_response_trailers(
  self,
  _,
) {
  if self.compress {
    compress_body()
  }
  Continue
}

///|
fn init {
  @moonproxy.set_root_context(fn(_) {
    DeflateRoot::{ content_types: ["text/", "application/json"], }
  })
}
