# moonproxy

[![CI](https://github.com/sundaysebasidian-byte/moonproxy/actions/workflows/ci.yml/badge.svg)](https://github.com/sundaysebasidian-byte/moonproxy/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

用 MoonBit 编写 Envoy 插件的 SDK，实现 Proxy-Wasm ABI v0.2.1。

- **SDK**：HTTP 和 TCP 过滤器、HTTP callout、gRPC 调用与双向流、共享数据、队列、指标、定时器、foreign function。插件只实现用得到的回调，出错时按 `error_policy` 放行或拒绝，请求不会挂住。
- **模拟宿主 `proxytest`**：不启动 Envoy，在 `moon test` 里跑完整个请求生命周期。规则对照 Envoy 源码编写，例如 headers 放行后再改会得到和 Envoy 相同的 `BadArgument`。
- **真实宿主验证**：全部示例插件每次提交都在 CI 的真实 Envoy 里跑端到端测试，覆盖 1.34、1.37、1.38、1.39 和 1.40；也装进真实部署的 Istio 和 Higress 网关里运行（Higress 不含 TCP 插件）。

## 环境要求

| 用途 | 需要 |
|---|---|
| 编写、测试、构建插件 | MoonBit，moonc ≥ 1.0.0-rc3（`moon version --all` 查看）；C 编译器（`native` 目标的单测用） |
| 生成 ABI 导出 | Python 3 |
| 在 Envoy 里运行 | Docker |

安装 MoonBit：

```bash
curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash
```

## 快速开始

下面从空目录写一个插件：没有 `x-api-key` 的请求回 401，其余的加一个 header 后放行。

**1. 新建模块并安装 SDK**

```bash
moon new my_filter --user me --name my_filter
cd my_filter
rm -r cmd my_filter_test.mbt my_filter_wbtest.mbt
moon add sundaysebasidian-byte/moonproxy
```

**2. 把 `moon.pkg` 改成**

```text
import {
  "sundaysebasidian-byte/moonproxy",
}

import {
  "sundaysebasidian-byte/moonproxy/proxytest",
} for "test"
```

**3. 把 `my_filter.mbt` 改成**

```moonbit
priv struct Root {}

impl @moonproxy.RootContext for Root with fn new_http_context(_, _) {
  Some(Stream::{ })
}

priv struct Stream {}

impl @moonproxy.HttpContext for Stream with fn on_request_headers(_, _, _) {
  if @moonproxy.get_request_header("x-api-key") is None {
    @moonproxy.send_http_response(401, [], b"missing key")
    return Pause
  }
  @moonproxy.add_request_header("x-checked-by", "moonbit")
  Continue
}

fn init {
  @moonproxy.set_root_context(fn(_) { Root::{ } })
}
```

**4. 新建 `my_filter_test.mbt`**

```moonbit
test "rejects requests without a key" {
  let emu = @proxytest.HostEmulator::new()
  assert_true(emu.start())
  let id = emu.init_http()
  inspect(emu.call_on_request_headers(id, [(":path", "/")]), content="Pause")
  guard emu.local_response(id) is Some(r) else { fail("expected 401") }
  inspect(r.status_code, content="401")
}
```

**5. 生成 ABI 导出、测试、构建**

```bash
python3 .mooncakes/sundaysebasidian-byte/moonproxy/scripts/gen_exports.py .
moon test --target native
moon build --target wasm --release
```

`gen_exports.py` 写出 `exports.mbt`（宿主调用的入口）并在 `moon.pkg` 里补上链接设置；升级 SDK 后重新运行一次。上线前可以加 `--callbacks` 只导出用到的回调，减少每个请求的开销，见 [docs/api.md](docs/api.md)。单测要写明 `--target native`（或 `wasm-gc`、`js`），因为 `wasm` 产物只能由代理宿主加载。

**6. 在 Envoy 里运行**

```bash
docker run --rm -p 10000:10000 \
  -v "$PWD/_build/wasm/release/build/my_filter.wasm:/plugin.wasm:ro" \
  -v "$PWD/.mooncakes/sundaysebasidian-byte/moonproxy/examples/minimal/envoy.yaml:/envoy.yaml:ro" \
  envoyproxy/envoy:v1.40.2 envoy -c /envoy.yaml
```

另开一个终端：

```bash
curl -i localhost:10000                    # 401 missing key
curl -i -H 'x-api-key: k' localhost:10000  # 200 hello
```

第二个请求在 Envoy 的访问日志里是 `200 x-checked-by=moonbit`（日志约 10 秒刷新一次）。这个插件就是 [examples/minimal](examples/minimal)，上面的代码与它一致，由 CI 检查。

## 示例

| 示例 | 功能 | 用到的能力 |
|---|---|---|
| [minimal](examples/minimal) | 快速开始里的插件 | 直接回复、改请求头 |
| [http_headers](examples/http_headers) | 加响应头、记录请求 | 插件配置、日志 |
| [api_key_auth](examples/api_key_auth) | API key 鉴权，向上游传递调用方身份 | 配置校验、改请求头、Higress `matchRules` |
| [rate_limit](examples/rate_limit) | 跨 worker 的令牌桶限流 | 共享数据与 CAS、属性 |
| [ext_authz](examples/ext_authz) | 调用外部 HTTP 服务鉴权 | HTTP callout、暂停与恢复 |
| [grpc_health](examples/grpc_health) | 后端不健康时直接回 503 | gRPC 流、gRPC 调用、定时器 |
| [pii_mask](examples/pii_mask) | 响应里的手机号、身份证号、银行卡号脱敏 | 改响应 body、SSE 流式处理 |
| [ai_guard](examples/ai_guard) | LLM 请求的模型白名单、敏感词、token 上限 | 缓冲并改写请求 body |
| [deflate](examples/deflate) | 压缩响应 | foreign function、trailer |
| [tcp_quota](examples/tcp_quota) | 限制每条 TCP 连接的流量 | TCP 过滤器、指标 |

每个目录都有插件源码和单测，配置项写在 `plugin.mbt` 开头。它们用来演示 SDK，上线前请按自己的场景审查。

## 在本仓库里构建和测试

```bash
git clone https://github.com/sundaysebasidian-byte/moonproxy.git
cd moonproxy
moon check --target wasm --deny-warn
moon test --target native
moon build --target wasm --release
```

示例插件构建在 `_build/wasm/release/build/examples/<名字>/<名字>.wasm`。Envoy 端到端测试（Linux，需要 Docker）：

```bash
mkdir -p plugins && cp _build/wasm/release/build/examples/*/*.wasm plugins/
python3 -m venv .venv && .venv/bin/pip install -r e2e/requirements.txt
.venv/bin/python e2e/run.py plugins
```

[CI](.github/workflows/ci.yml) 在固定的 moonc 1.0.0-rc3 和最新版上各跑一遍：

| 步骤 | 内容 |
|---|---|
| 检查 | 四个后端的类型检查（警告视为错误）、格式、接口文件和生成代码是否最新 |
| 单元测试 | `proxytest` 上的 SDK 与示例测试，`wasm-gc`、`js`、`native` 三个目标 |
| 构建 | 全部示例编译成 wasm，核对导出和导入，再由 JS 宿主直接按 ABI 驱动，含内存增长检查 |
| 端到端 | 全部示例和上面的快速开始在 Envoy 1.34.1、1.37.11、1.38.9、1.39.6、1.40.2 里各运行一遍 |
| Istio | 全部示例通过 `TrafficExtension` 和 `WasmPlugin` 装进 Istio 1.31.6、1.32.2 的入口网关，跑同一套端到端检查 |
| Higress | 除 tcp_quota 外的示例通过 `WasmPlugin` 逐个装进 Higress 2.2.8 的网关，跑同一套端到端检查；api_key_auth 另外验证 `matchRules` |
| 发布包 | 从 `moon package` 的归档建一个独立模块，测试并构建 |

## 文档

- [docs/api.md](docs/api.md)：ABI、moonproxy、Rust SDK 三者的对照表，适合从 Rust SDK 迁移时查找
- [docs/deploy.md](docs/deploy.md)：在 Istio 和 Higress 里加载插件，用 Higress 的 `matchRules` 按路由区分配置
- [docs/emulator.md](docs/emulator.md)：模拟宿主建模了哪些 Envoy 规则，哪些没有
- [docs/verification.md](docs/verification.md)：发现过的问题和守住它们的测试
- [docs/distribution.md](docs/distribution.md)：源码包里有什么，怎么核对
- [bench/README.md](bench/README.md)：与 Rust SDK 的性能对比
- [CHANGELOG.md](CHANGELOG.md)：版本变更与升级说明

## 限制

- 只在上面列出的 Envoy、Istio 和 Higress 版本上验证过，模拟宿主的规则以 Envoy 1.34 的源码为准。
- Higress 没有 TCP 插件。
- gRPC 消息是原始 protobuf 字节，编解码需要自备；[grpc_health](examples/grpc_health/health.mbt) 里有一个手写的小例子。
- 每个请求的额外开销高于 Rust SDK：基准插件只导出用到的回调、全程用字节接口，约为 1.3 倍；不做这些优化会更高，见[基准](bench/README.md)。
- 插件里请用 `@moonproxy.log_info` 等函数写日志，Envoy 不提供 `println` 需要的宿主函数。

## 许可证

[Apache-2.0](LICENSE)。参考过的 Envoy、proxy-wasm-cpp-host 和 proxy-wasm Rust SDK 都是 Apache-2.0，说明见 [NOTICE](NOTICE)。
