///|
/// API-key authentication.
///
/// Configuration:
/// ```json
/// {"header": "x-api-key", "keys": {"k-123": "alice", "k-456": "bob"}}
/// ```
///
/// - no key: 401 with `www-authenticate`;
/// - unknown key: 403;
/// - valid key: the key header is removed (it never reaches the upstream)
///   and `x-consumer: <name>` is added.
///
/// In Higress, `matchRules` can give routes, domains or services their own
/// keys. Without a `defaultConfig` all other requests pass unauthenticated.
///
/// The plugin runs with `FailClosed`: if anything unexpected fails, the
/// request is rejected rather than let through unauthenticated.

///|
priv struct AuthConfig {
  header : String
  keys : Map[String, String]
}

///|
priv struct AuthRoot {
  mut rules : @higress.Rules[AuthConfig]?
  mut allowed : @moonproxy.Metric?
  mut denied : @moonproxy.Metric?
}

///|
fn parse_config(cfg : Json) -> AuthConfig raise {
  guard cfg is { "keys": Object(keys), .. } else {
    fail("configuration needs a \"keys\" object")
  }
  let parsed : Map[String, String] = Map([])
  for key, consumer in keys {
    guard key != "" else { fail("a key must not be empty") }
    guard consumer is String(name) else {
      fail("consumer of a key must be a string")
    }
    parsed[key] = name
  }
  let header = match cfg {
    { "header": String(h), .. } if h != "" => h.to_lower()
    { "header": _, .. } => fail("\"header\" must be a header name")
    _ => "x-api-key"
  }
  { header, keys: parsed, }
}

///|
impl @moonproxy.RootContext for AuthRoot with fn on_plugin_start(self, _) {
  // Parse everything first: a rejected reconfiguration must leave the
  // previous, working key set in place.
  let rules = @higress.Rules::parse(
    @moonproxy.get_plugin_configuration(),
    parse_config,
  )
  self.rules = Some(rules)
  self.allowed = Some(@moonproxy.Metric::counter("api_key_auth.allowed"))
  self.denied = Some(@moonproxy.Metric::counter("api_key_auth.denied"))
  true
}

///|
/// A bug in the plugin must reject the request, not let it through.
impl @moonproxy.RootContext for AuthRoot with fn error_policy(_) {
  FailClosed
}

///|
impl @moonproxy.RootContext for AuthRoot with fn new_http_context(self, _) {
  Some(AuthStream::{ root: self, })
}

///|
priv struct AuthStream {
  root : AuthRoot
}

///|
fn bump(m : @moonproxy.Metric?) -> Unit raise {
  if m is Some(metric) {
    metric.increment()
  }
}

///|
fn reject(code : Int32, msg : String) -> Unit raise {
  @moonproxy.send_http_response(
    code,
    [("content-type", "application/json"), ("www-authenticate", "ApiKey")],
    @utf8.encode("{\"error\":\"\{msg}\"}"),
    details="api_key_auth",
  )
}

///|
impl @moonproxy.HttpContext for AuthStream with fn on_request_headers(
  self,
  _,
  _,
) {
  let root = self.root
  guard root.rules is Some(rules) else { fail("not configured") }
  guard rules.get() is Some(config) else { return Continue }
  guard @moonproxy.get_request_header(config.header) is Some(key) else {
    bump(root.denied)
    reject(401, "missing api key")
    return Pause
  }
  guard config.keys.get(key) is Some(consumer) else {
    bump(root.denied)
    reject(403, "invalid api key")
    return Pause
  }
  @moonproxy.remove_request_header(config.header)
  @moonproxy.replace_request_header("x-consumer", consumer)
  bump(root.allowed)
  Continue
}

///|
fn init {
  @moonproxy.set_root_context(fn(_) {
    AuthRoot::{ rules: None, allowed: None, denied: None, }
  })
}
