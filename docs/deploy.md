# 在 Istio 和 Higress 里使用插件

下面的写法和 CI 里跑的一致：[e2e/istio.py](../e2e/istio.py)、[e2e/higress.py](../e2e/higress.py)。

## 打包成 OCI 镜像

两者都能从镜像仓库拉取插件，镜像里放一个 `plugin.wasm`：

```bash
cp _build/wasm/release/build/my_filter.wasm plugin.wasm
printf 'FROM scratch\nCOPY plugin.wasm plugin.wasm\n' > Dockerfile
docker build -t registry.example.com/my_filter:v1 .
docker push registry.example.com/my_filter:v1
```

## Istio

1.30 起用 `TrafficExtension`，挂到入口网关：

```yaml
apiVersion: extensions.istio.io/v1alpha1
kind: TrafficExtension
metadata:
  name: my-filter
  namespace: istio-system
spec:
  selector:
    matchLabels:
      istio: ingressgateway
  wasm:
    url: oci://registry.example.com/my_filter:v1
    failStrategy: FAIL_CLOSE
    pluginConfig:
      header: x-powered-by
```

- TCP 过滤器加 `type: NETWORK`。
- 只作用于某个端口时加 `match: [{ports: [{number: 8080}]}]`。
- 旧的 `WasmPlugin` 仍可用：`kind` 换成 `WasmPlugin`，`wasm` 下的字段直接写在 `spec` 里。

## Higress

```yaml
apiVersion: extensions.higress.io/v1alpha1
kind: WasmPlugin
metadata:
  name: my-filter
  namespace: higress-system
spec:
  url: oci://registry.example.com/my_filter:v1
  failStrategy: FAIL_CLOSE
  defaultConfig:
    header: x-powered-by
```

- `defaultConfig` 对网关的所有路由生效，按路由区分见下一节。
- `WasmPlugin` 没有 TCP 过滤器类型，`tcp_quota` 这类插件用不了。

### 按路由、域名或服务区分配置

`matchRules` 给一部分请求单独的配置：

```yaml
spec:
  defaultConfig:
    keys: {k-1: alice}
  matchRules:
    - ingress: [admin]              # 路由名；不在 higress-system 里的写成 命名空间/名字
      config:
        keys: {k-9: root}
    - domain: ["*.example.com"]     # 通配符只能在开头或结尾
      config:
        keys: {k-2: bob}
    - service: ["orders.static:80"] # 端口可省略
      config:
        keys: {k-3: carol}
```

Higress 只把规则放进插件配置，匹配由插件自己做，所以插件要用 `higress` 包读配置，否则规则不起作用。在 `moon.pkg` 里导入 `sundaysebasidian-byte/moonproxy/higress`，然后：

```moonbit nocheck
// on_plugin_start：parse_config 把一份 JSON 配置变成插件自己的类型，
// defaultConfig 和每条规则各调用一次
self.rules = Some(
  @higress.Rules::parse(@moonproxy.get_plugin_configuration(), parse_config),
)

// on_request_headers：没有适用的配置时放行
guard rules.get() is Some(config) else { return Continue }
```

完整例子见 [examples/api_key_auth](../examples/api_key_auth/plugin.mbt)。没有规则的普通配置照常可用，同一个插件不用改就能放进 Envoy 和 Istio。

规则的含义和 Higress 的 Go SDK 一致：

- 按书写顺序取第一条匹配的规则；都不匹配时用 `defaultConfig`，没有 `defaultConfig` 就是 `None`。规则的配置不会和 `defaultConfig` 合并。
- 同一条规则里，`ingress` 和 `service` 要同时满足；`ingress` 和 `domain` 都写时只看 `ingress`；`domain` 和 `service` 都写时只看 `domain`。
- `domain` 不区分大小写，忽略端口。
- `configDisable: true` 的规则不会下发，对应的请求会继续匹配后面的规则，直到 `defaultConfig`。

有一处更严格：任何一份配置解析失败，整个插件配置都会被拒绝。Go SDK 在 `defaultConfig` 出错而规则正确时会忽略 `defaultConfig`，鉴权类插件会因此放行本该拦下的请求。

## 插件调用外部服务

`dispatch_http_call` 和 gRPC 调用要填 Envoy 的 cluster 名，网关生成的名字是：

| 网关 | cluster 名 | 例子 |
|---|---|---|
| Istio | `outbound\|端口\|\|主机名` | `outbound\|8082\|\|authz.test` |
| Higress，服务来源为固定地址 | `outbound\|80\|\|名字.static` | `outbound\|80\|\|authz.static` |

Higress 的网关只会收到有路由指向的 cluster，所以插件要调用的服务也得有一条路由。
