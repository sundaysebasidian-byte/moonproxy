# moonproxy

[![CI](https://github.com/sundaysebasidian-byte/moonproxy/actions/workflows/ci.yml/badge.svg)](https://github.com/sundaysebasidian-byte/moonproxy/actions/workflows/ci.yml)
[![License: Apache-2.0](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

`moonproxy` 是 MoonBit 的 Proxy-Wasm ABI v0.2.1 SDK。插件产物使用 `wasm` 后端构建，本地模拟宿主 `proxytest` 支持在 `wasm-gc`、JS 与 `native` 目标下运行单元测试。

## 能力与 0.1.2 变更

- **基础能力**：支持基础 HTTP/TCP、header/body/trailer、HTTP callout、共享状态与 metrics。
- **0.1.2 行为**：
  - `HttpCallResponse::header_values` 支持读取多个同名字段，旧 `header()` 仍取首值。
  - 本地模拟宿主反映经响应过滤器改写的本地状态码。
  - `http_headers` 日志会去掉查询参数，但不改变转发内容；请求路径本身仍可能包含敏感值。

更多说明见 [docs/api.md](docs/api.md)、[docs/emulator.md](docs/emulator.md) 与 [CHANGELOG.md](CHANGELOG.md)。

## 安装

在 MoonBit 项目中添加依赖：

```bash
moon add sundaysebasidian-byte/moonproxy
```

在插件包的 `moon.pkg` 中导入 SDK；测试再导入模拟宿主：

```text
import {
  "sundaysebasidian-byte/moonproxy",
}

import {
  "sundaysebasidian-byte/moonproxy/proxytest",
} for "test"
```

## 快速开始

最小示例与对应测试请参考 [examples/minimal/plugin.mbt](examples/minimal/plugin.mbt) 和 [examples/minimal/plugin_test.mbt](examples/minimal/plugin_test.mbt)。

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

在项目根目录，用 [scripts/gen_exports.py](scripts/gen_exports.py) 为插件包生成 ABI 导出。下面假设插件位于 `your_plugin/`，先下载与 SDK 同版本的脚本，再运行单元测试和构建：

```sh
curl -fsSLO https://raw.githubusercontent.com/sundaysebasidian-byte/moonproxy/v0.1.2/scripts/gen_exports.py
python3 gen_exports.py your_plugin
```

```bash
moon test --target native
moon build --target wasm --release
```

## 示例

以下均为参考示例，不提供生产保证：

- [examples/minimal](examples/minimal)：最小插件与测试参考（[plugin.mbt](examples/minimal/plugin.mbt)、[plugin_test.mbt](examples/minimal/plugin_test.mbt)）。
- [examples/http_headers](examples/http_headers)：HTTP Header 处理参考（日志去掉查询参数但不改转发内容，路径本身仍可能含敏感值）。
- [examples/rate_limit](examples/rate_limit)：限流参考示例。
- [examples/ext_authz](examples/ext_authz)：外部鉴权参考示例。

## 验证

自动化检查定义在 [.github/workflows/ci.yml](.github/workflows/ci.yml)，完整流程见 [docs/verification.md](docs/verification.md) 与 [docs/distribution.md](docs/distribution.md)：

- **本地单测**：通过 `proxytest` 模拟宿主运行，可在 `wasm-gc`、JS、`native` 目标执行。
- **归档与 ABI 检查**：源码归档会核对 [LICENSE](LICENSE)、[NOTICE](NOTICE) 及 Git 文件内容，并在单独模块中从归档编译示例、检查 Wasm ABI；该流程与真实 Envoy 测试分开执行。
- **真实宿主验证**：CI 配置使用原生 Envoy 1.34.1，实际结果见 [Actions](https://github.com/sundaysebasidian-byte/moonproxy/actions)。
- **历史基准**：方法见 [bench/run.py](bench/run.py)，历史数据见[基准记录](bench/README.md)，不是 0.1.2 的成绩。

## 边界

- **宿主范围**：未验证 Istio、Higress 和其他 Envoy 版本。
- **实现边界**：`proxytest` 只模拟已建模的规则；SDK 暂不支持 gRPC callout 或 foreign function。
- **示例与日志**：示例不是生产配置。即使去掉查询参数，也不要把敏感值写入可记录的路径。

真实 Envoy 装载配置见 [e2e/envoy_config.py](e2e/envoy_config.py)。插件日志请用 SDK 日志接口；Envoy 不提供 `println` 所需的 WASI 宿主环境。

## 许可证

许可证与相关声明详见 [LICENSE](LICENSE) 和 [NOTICE](NOTICE)。
