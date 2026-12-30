///|
/// `matchRules` of a Higress `WasmPlugin`: a configuration per route, domain
/// or service.
///
/// Higress does not match the rules itself. It hands the plugin one JSON
/// object: the fields of `defaultConfig` plus `_rules_`, an array with the
/// `config` of every rule and its conditions as `_match_*_` fields. `Rules`
/// parses that object and picks the configuration of a request the way
/// Higress' own Go SDK does:
///
/// - the first rule that matches wins, in the order they are written; a
///   request no rule matches gets `defaultConfig`, or nothing without one;
/// - the values within a condition are alternatives;
/// - `ingress` and `service` in the same rule must both match; next to
///   `ingress`, `domain` is ignored; `domain` in turn wins over `service`.
///
/// A plain configuration without `_rules_` is a `defaultConfig` on its own,
/// so a plugin using `Rules` runs unchanged in Envoy and Istio.
struct Rules[C] {
  rules : Array[(Condition, C)]
  default : C?
}

///|
priv enum Condition {
  Route(Array[String])
  RouteAndService(Array[String], Array[String])
  Domain(Array[String])
  Service(Array[String])
  RoutePrefix(Array[String])
}

///|
/// The plugin configuration does not have the shape Higress produces.
#derive(Debug)
pub suberror ConfigError {
  ConfigError(String)
}

///|
/// Parse a plugin configuration, usually `get_plugin_configuration()`, in
/// `on_plugin_start`. `parse` turns one configuration object into the
/// plugin's own type; it runs for `defaultConfig` and for every rule, never
/// sees the `_rules_` and `_match_*_` fields, and raises to reject.
///
/// Raises if any part is invalid, so that a mistake in one rule cannot
/// silently leave its requests with another configuration. An empty
/// configuration is parsed as `{}`; with `_rules_` and nothing else there is
/// no default configuration.
pub fn[C] Rules::parse(
  config : Bytes,
  parse : (Json) -> C raise,
) -> Rules[C] raise {
  let json = if config.length() == 0 {
    Json::object(Map([]))
  } else {
    @json.parse(@utf8.decode(config))
  }
  guard json is Object(fields) else {
    raise ConfigError("the plugin configuration must be a JSON object")
  }
  let own : Map[String, Json] = Map([])
  for name, value in fields {
    if name != "_rules_" {
      own[name] = value
    }
  }
  let rules = match fields.get("_rules_") {
    None => []
    Some(Array(items)) => items.map(fn(item) raise { parse_rule(item, parse) })
    Some(_) => raise ConfigError("_rules_ must be an array")
  }
  let default = if own.is_empty() && !rules.is_empty() {
    None
  } else {
    Some(parse(Json::object(own)))
  }
  { rules, default, }
}

///|
fn[C] parse_rule(
  item : Json,
  parse : (Json) -> C raise,
) -> (Condition, C) raise {
  guard item is Object(fields) else {
    raise ConfigError("a rule must be a JSON object")
  }
  let routes = names(fields, "_match_route_")
  let domains = names(fields, "_match_domain_")
  let services = names(fields, "_match_service_")
  let prefixes = names(fields, "_match_route_prefix_")
  let condition = if !routes.is_empty() {
    if services.is_empty() {
      Route(routes)
    } else {
      RouteAndService(routes, services)
    }
  } else if !domains.is_empty() {
    Domain(domains.map(fn(d) { d.to_lower() }))
  } else if !services.is_empty() {
    Service(services)
  } else if !prefixes.is_empty() {
    RoutePrefix(prefixes)
  } else {
    raise ConfigError("a rule needs a route, domain or service to match")
  }
  let own : Map[String, Json] = Map([])
  for name, value in fields {
    if !(name
      is ("_match_route_"
      | "_match_domain_"
      | "_match_service_"
      | "_match_route_prefix_")) {
      own[name] = value
    }
  }
  (condition, parse(Json::object(own)))
}

///|
fn names(fields : Map[String, Json], key : String) -> Array[String] raise {
  match fields.get(key) {
    None | Some(Null) => []
    Some(Array(items)) => {
      let out = []
      for item in items {
        guard item is String(name) else {
          raise ConfigError("\{key} must contain strings")
        }
        if name != "" {
          out.push(name)
        }
      }
      out
    }
    Some(_) => raise ConfigError("\{key} must be an array")
  }
}

///|
/// The configuration for the current request, or `None` if the plugin should
/// leave it alone. Call it in `on_request_headers` and keep the result for
/// the later callbacks: `domain` is compared with `:authority`, which the
/// plugin itself or a later filter may change.
pub fn[C] Rules::get(self : Rules[C]) -> C? raise @moonproxy.HostError {
  if self.rules.is_empty() {
    return self.default
  }
  let route = @moonproxy.get_property_string(["route_name"]).unwrap_or("")
  let cluster = @moonproxy.get_property_string(["cluster_name"]).unwrap_or("")
  let host = host_of(@moonproxy.get_request_header(":authority").unwrap_or(""))
  for rule in self.rules {
    let (condition, config) = rule
    let matched = match condition {
      Route(routes) => routes.contains(route)
      RouteAndService(routes, services) =>
        routes.contains(route) && service_matches(services, cluster)
      Domain(domains) => domains.iter().any(fn(d) { domain_matches(d, host) })
      Service(services) => service_matches(services, cluster)
      RoutePrefix(prefixes) =>
        prefixes.iter().any(fn(p) { route.has_prefix(p) })
    }
    if matched {
      return Some(config)
    }
  }
  self.default
}

///|
/// Lower-cased, without the port. The colons of an IPv6 address are inside
/// brackets.
fn host_of(authority : String) -> String {
  let host = match authority.rev_find(":") {
    Some(colon) if !authority[colon:].contains("]") => authority[:colon]
    _ => authority[:]
  }
  host.to_owned().to_lower()
}

///|
/// `*` is a wildcard at the start or else at the end of the pattern.
fn domain_matches(pattern : String, host : String) -> Bool {
  if pattern.strip_prefix("*") is Some(suffix) {
    host.has_suffix(suffix)
  } else if pattern.strip_suffix("*") is Some(prefix) {
    host.has_prefix(prefix)
  } else {
    host == pattern
  }
}

///|
/// Higress names clusters `outbound|port|subset|host`; a rule names the host,
/// optionally with `:port`.
fn service_matches(services : Array[String], cluster : String) -> Bool {
  guard cluster.split("|").to_array() is [_, port, _, host] else {
    return false
  }
  let host = host.to_owned()
  services.iter().any(fn(s) { s == host || s == "\{host}:\{port}" })
}
