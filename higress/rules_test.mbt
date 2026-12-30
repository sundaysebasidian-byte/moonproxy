///|
/// Tags the request with the `name` of the configuration that applies.
priv struct Tagger {
  mut rules : @higress.Rules[String]?
}

///|
fn parse_name(config : Json) -> String raise {
  guard config is Object(fields) &&
    fields.length() == 1 &&
    fields.get("name") is Some(String(name)) else {
    fail("unexpected configuration \{config.stringify()}")
  }
  name
}

///|
impl @moonproxy.RootContext for Tagger with fn on_plugin_start(self, _) {
  self.rules = Some(
    @higress.Rules::parse(@moonproxy.get_plugin_configuration(), parse_name),
  )
  true
}

///|
impl @moonproxy.RootContext for Tagger with fn new_http_context(self, _) {
  Some(TaggerStream::{ root: self, })
}

///|
priv struct TaggerStream {
  root : Tagger
}

///|
impl @moonproxy.HttpContext for TaggerStream with fn on_request_headers(
  self,
  _,
  _,
) {
  if self.root.rules.unwrap().get() is Some(name) {
    @moonproxy.replace_request_header("x-rule", name)
  }
  Continue
}

///|
fn start(config : String) -> (@proxytest.HostEmulator, Bool) {
  @moonproxy.set_root_context(fn(_) { Tagger::{ rules: None, } })
  let emu = @proxytest.HostEmulator::new(plugin_config=@utf8.encode(config))
  let ok = emu.start()
  (emu, ok)
}

///|
/// The name of the configuration a request gets, "-" for none.
fn pick(
  config : String,
  authority~ : String = "example.com",
  route? : String,
  cluster? : String,
) -> String raise {
  let (emu, ok) = start(config)
  assert_true(ok)
  if route is Some(r) {
    emu.set_property(["route_name"], @utf8.encode(r))
  }
  if cluster is Some(c) {
    emu.set_property(["cluster_name"], @utf8.encode(c))
  }
  let id = emu.init_http()
  let _ = emu.call_on_request_headers(id, [
    (":authority", authority),
    (":path", "/"),
  ])
  for header in emu.request_headers(id) {
    if header.0 == "x-rule" {
      return header.1
    }
  }
  "-"
}

///|
test "a configuration without rules applies to every request" {
  inspect(pick("{\"name\": \"all\"}"), content="all")
  inspect(
    pick("{\"name\": \"all\", \"_rules_\": []}", route="r"),
    content="all",
  )
}

///|
test "routes match by name, others get the default" {
  let config =
    #|{"name": "default", "_rules_": [
    #|  {"_match_route_": ["a", "b"], "_match_domain_": [], "name": "ab"}]}
  inspect(pick(config, route="a"), content="ab")
  inspect(pick(config, route="b"), content="ab")
  inspect(pick(config, route="abc"), content="default")
  inspect(pick(config), content="default")
}

///|
test "without a default other requests get nothing" {
  let config =
    #|{"_rules_": [{"_match_route_": ["a"], "name": "a"}]}
  inspect(pick(config, route="a"), content="a")
  inspect(pick(config, route="b"), content="-")
}

///|
test "the first matching rule wins" {
  let config =
    #|{"_rules_": [
    #|  {"_match_domain_": ["*.example.com"], "name": "wide"},
    #|  {"_match_domain_": ["a.example.com"], "name": "exact"},
    #|  {"_match_route_": ["r"], "name": "route"}]}
  inspect(pick(config, authority="a.example.com", route="r"), content="wide")
  inspect(pick(config, authority="other", route="r"), content="route")
}

///|
test "domains ignore case and port and take one wildcard" {
  let config =
    #|{"_rules_": [
    #|  {"_match_domain_": ["API.example.com"], "name": "exact"},
    #|  {"_match_domain_": ["*.example.com"], "name": "suffix"},
    #|  {"_match_domain_": ["internal.*"], "name": "prefix"},
    #|  {"_match_domain_": ["[::1]"], "name": "v6"}]}
  for
    c in [
      ("api.example.com", "exact"),
      ("Api.Example.Com:8443", "exact"),
      ("x.y.EXAMPLE.com:80", "suffix"),
      ("example.com", "-"),
      ("internal.test", "prefix"),
      ("[::1]:8080", "v6"),
      ("[::1]", "v6"),
      ("[::2]", "-"),
    ] {
    assert_eq(pick(config, authority=c.0), c.1)
  }
  inspect(
    pick("{\"_rules_\": [{\"_match_domain_\": [\"*\"], \"name\": \"any\"}]}"),
    content="any",
  )
}

///|
test "services match the host of the cluster, with or without port" {
  let config =
    #|{"_rules_": [
    #|  {"_match_service_": ["a.static:81"], "name": "port"},
    #|  {"_match_service_": ["a.static"], "name": "host"}]}
  for
    c in [
      ("outbound|81||a.static", "port"),
      ("outbound|80|v1|a.static", "host"),
      ("outbound|81||b.static", "-"),
      ("a.static", "-"),
    ] {
    assert_eq(pick(config, cluster=c.0), c.1)
  }
}

///|
test "conditions combine as in Higress" {
  let both =
    #|{"_rules_": [{"_match_route_": ["r"], "_match_service_": ["a.static"], "name": "both"}]}
  let a = "outbound|80||a.static"
  inspect(pick(both, route="r", cluster=a), content="both")
  inspect(pick(both, route="r"), content="-")
  inspect(pick(both, route="x", cluster=a), content="-")
  let route_first =
    #|{"_rules_": [{"_match_route_": ["r"], "_match_domain_": ["d"], "name": "route"}]}
  inspect(pick(route_first, route="r"), content="route")
  inspect(pick(route_first, authority="d"), content="-")
  let domain_first =
    #|{"_rules_": [{"_match_domain_": ["d"], "_match_service_": ["a.static"], "name": "domain"}]}
  inspect(pick(domain_first, authority="d"), content="domain")
  inspect(pick(domain_first, cluster=a), content="-")
  let prefix =
    #|{"_rules_": [{"_match_route_prefix_": ["grpc-"], "name": "prefix"}]}
  inspect(pick(prefix, route="grpc-x"), content="prefix")
  inspect(pick(prefix, route="x-grpc-"), content="-")
}

///|
test "invalid configurations are rejected" {
  for
    config in [
      "", "[]", "{", "{}",
      // No condition, or only blank ones.
       "{\"_rules_\": [{\"name\": \"x\"}]}", "{\"_rules_\": [{\"_match_route_\": [\"\"], \"name\": \"x\"}]}",
      "{\"_rules_\": {}}", "{\"_rules_\": [1]}", "{\"_rules_\": [{\"_match_route_\": \"a\", \"name\": \"x\"}]}",
      "{\"_rules_\": [{\"_match_route_\": [1], \"name\": \"x\"}]}",
      // The plugin's own parser refuses the rule, or the default next to it.
       "{\"name\": \"d\", \"_rules_\": [{\"_match_route_\": [\"a\"]}]}", "{\"bad\": 1, \"_rules_\": [{\"_match_route_\": [\"a\"], \"name\": \"x\"}]}",
    ] {
    let (_, ok) = start(config)
    assert_false(ok)
  }
}
