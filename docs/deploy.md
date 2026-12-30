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

- 配置写在 `defaultConfig`，对网关的所有路由生效。
- `matchRules`（按路由或域名区分配置）不能直接用：Higress 把规则放进插件配置的 `_rules_` 字段，由插件自己匹配，moonproxy 没有实现。
- `WasmPlugin` 没有 TCP 过滤器类型，`tcp_quota` 这类插件用不了。

## 插件调用外部服务

`dispatch_http_call` 和 gRPC 调用要填 Envoy 的 cluster 名，网关生成的名字是：

| 网关 | cluster 名 | 例子 |
|---|---|---|
| Istio | `outbound\|端口\|\|主机名` | `outbound\|8082\|\|authz.test` |
| Higress，服务来源为固定地址 | `outbound\|80\|\|名字.static` | `outbound\|80\|\|authz.static` |

Higress 的网关只会收到有路由指向的 cluster，所以插件要调用的服务也得有一条路由。
