# API 对照表

本页把 proxy-wasm ABI 0.2.1 的宿主调用（host call）和回调，与 moonproxy 的函数、官方 [proxy-wasm Rust SDK](https://github.com/proxy-wasm/proxy-wasm-rust-sdk) 的函数一一对应，方便从 Rust SDK 或 ABI 文档迁移过来时查找。完整签名见 [pkg.generated.mbti](../pkg.generated.mbti)。

约定：

- moonproxy 的宿主调用失败时抛出 `HostError(message, status)`，`status` 是 ABI 的状态码（`NotFound`、`BadArgument` 等）；Rust SDK 对应的是 `Result<_, Status>`。
- “不存在”一律用 `None` 表示（如 `get_header`、`get_property`），不抛错。
- 带 `request_` / `response_` 的函数是对应 `MapType` / `BufferType` 版本的简写，下表只列通用版本。

## 回调

插件实现 `RootContext`、`HttpContext`、`TcpContext` 三个 trait，每个方法都有默认实现，只写需要的。导出函数由 `scripts/gen_exports.py` 生成，不用手写。

默认导出全部回调，宿主每个请求都会逐个调用，没实现的也一样。请求量大时可以只导出用到的，宿主会跳过其余的：

```bash
python3 .mooncakes/sundaysebasidian-byte/moonproxy/scripts/gen_exports.py --callbacks on_request_headers,on_response_headers .
```

- 名字是下表的 ABI 导出去掉 `proxy_` 前缀。清单存在 `exports.mbt` 里，以后重新运行会沿用；`--callbacks all` 恢复全部导出。
- 没列出的回调在代理里不会执行，而单测的模拟宿主仍会调用它。为避免漏列，脚本发现本包实现了某个回调、或用了 `dispatch_http_call` 等需要回调的函数却没列出时，会报错退出，`--check` 也一样。它只看本包源码，来自其他包的回调要自己列上。
- 用 `node scripts/check_wasm.cjs plugin.wasm --exports exports.mbt` 核对编译结果；不带 `--exports` 时要求全部入口都在。

| ABI 导出 | moonproxy | Rust SDK |
|---|---|---|
| `proxy_on_vm_start` | `RootContext::on_vm_start` | `RootContext::on_vm_start` |
| `proxy_on_configure` | `RootContext::on_plugin_start` | `RootContext::on_configure` |
| `proxy_on_tick` | `RootContext::on_tick` | `RootContext::on_tick` |
| `proxy_on_queue_ready` | `RootContext::on_queue_ready` | `RootContext::on_queue_ready` |
| `proxy_on_done`（root） | `RootContext::on_plugin_done` | `RootContext::on_done` |
| `proxy_on_context_create` | `RootContext::new_http_context` / `new_tcp_context` | `create_http_context` / `create_stream_context` |
| `proxy_on_request_headers` 等 6 个 HTTP 回调 | `HttpContext::on_request_headers` 等，返回 `Action` | `HttpContext::on_http_request_headers` 等 |
| `proxy_on_new_connection`、`proxy_on_downstream_data` 等 | `TcpContext::on_new_connection` 等 | `StreamContext::on_new_connection` 等 |
| `proxy_on_http_call_response` | `dispatch_http_call` 传入的回调 | `Context::on_http_call_response` |
| `proxy_on_grpc_receive`、`proxy_on_grpc_close`（一元调用） | `dispatch_grpc_call` 传入的回调，成功和失败都到这里 | `Context::on_grpc_call_response` |
| `proxy_on_grpc_receive_initial_metadata` | `GrpcStreamHandler::on_initial_metadata` | `Context::on_grpc_stream_initial_metadata` |
| `proxy_on_grpc_receive`（流） | `GrpcStreamHandler::on_message` | `Context::on_grpc_stream_message` |
| `proxy_on_grpc_receive_trailing_metadata` | `GrpcStreamHandler::on_trailing_metadata` | `Context::on_grpc_stream_trailing_metadata` |
| `proxy_on_grpc_close`（流） | `GrpcStreamHandler::on_close` | `Context::on_grpc_stream_close` |
| `proxy_on_foreign_function` | `RootContext::on_foreign_function` | `Context::on_foreign_function` |
| `proxy_on_log` / `proxy_on_done` / `proxy_on_delete` | `on_log` / `on_done`；删除由 SDK 处理 | `on_log` / `on_done` |

和 Rust SDK 的一个区别：HTTP callout 和 gRPC 的响应直接交给发起时传入的闭包，不需要按 token 自己分发；回调里抛出的错误按 `RootContext::error_policy`（默认 `FailOpen`；鉴权类插件应返回 `FailClosed`）处理。

## Header、trailer 和元数据

| 宿主调用 | moonproxy | Rust SDK |
|---|---|---|
| `proxy_get_header_map_value` | `get_header(kind, name) -> String?` | `get_map_value` |
| 同上，按字节 | `get_header_bytes(kind, name) -> Bytes?` | `get_map_value_bytes` |
| `proxy_get_header_map_pairs` | `get_header_map(kind)` | `get_map` |
| 同上，按字节 | `get_header_map_bytes(kind)` | `get_map_bytes` |
| `proxy_set_header_map_pairs` | `set_header_map(kind, pairs)` | `set_map` |
| 同上，按字节 | `set_header_map_bytes(kind, pairs)` | `set_map_bytes` |
| `proxy_add_header_map_value` | `add_header(kind, name, value)` | `add_map_value` |
| 同上，按字节 | `add_header_bytes(kind, name, value)` | `add_map_value_bytes` |
| `proxy_replace_header_map_value` | `replace_header(kind, name, value)` | `set_map_value(.., Some(v))` |
| 同上，按字节 | `replace_header_bytes(kind, name, value)` | `set_map_value_bytes(.., Some(v))` |
| `proxy_remove_header_map_value` | `remove_header(kind, name)` | `set_map_value(.., None)` / `remove_map_value` |

文本版本把值按 UTF-8 解码，无效字节变成 U+FFFD。HTTP 允许 header 值里出现 obs-text（0x80–0xFF，RFC 9110 §5.5），需要原样读写这些字节时用 `_bytes` 版本。

`_bytes` 版本也更快，因为不用在 UTF-8 和 MoonBit 的 UTF-16 字符串之间来回转换。每个请求都要做的事可以全程用 `Bytes`，写法见 [http_headers](../examples/http_headers/plugin.mbt)。拼接用 `a + b`；`[..a, ..b]` 会逐步扩容，反而比用字符串慢。模拟宿主里的 header 和日志按文本保存，非 UTF-8 字节会变成 U+FFFD，代理里不会。

header map 在 ABI 上的编码（`serialize_map` / `deserialize_map` 及其 `_bytes` 版本）：小端 u32 个数，每对的 (名字长度, 值长度)，然后每对 `名字 \0 值 \0`。解码时检查长度和每个 `\0`，与 proxy-wasm-cpp-host 一致；格式不对抛 `ParseFailure`。

## Body 和 TCP 数据

| 宿主调用 | moonproxy | Rust SDK |
|---|---|---|
| `proxy_get_buffer_bytes` | `get_buffer(kind, start?, size?)`；`get_request_body()`、`get_downstream_data()` 等 | `get_buffer` / `get_http_request_body` 等 |
| `proxy_set_buffer_bytes` | `set_buffer(kind, start, size, data)`；`replace_request_body`、`append_request_body`、`prepend_request_body` 等 | `set_buffer` / `set_http_request_body` 等 |
| `proxy_get_buffer_bytes`（插件配置） | `get_plugin_configuration()`，只能在 `on_plugin_start` 里调用 | `get_plugin_configuration` |
| 同上（VM 配置） | `get_vm_configuration()` | `get_vm_configuration` |

## 流控制

| 宿主调用 | moonproxy | Rust SDK |
|---|---|---|
| `proxy_continue_stream` | `resume_http_request` / `resume_http_response` / `resume_downstream` / `resume_upstream` | 同名 |
| `proxy_close_stream` | `reset_http_stream` / `close_downstream` / `close_upstream` | `reset_http_request` / `close_downstream` / `close_upstream` |
| `proxy_send_local_response` | `send_http_response(status, headers, body, details?, grpc_status?)` | `send_http_response` |
| `proxy_http_call` | `dispatch_http_call(upstream, headers, body?, trailers?, timeout_ms?, callback)` | `dispatch_http_call` |
| `proxy_set_effective_context` | SDK 在 HTTP callout 和 gRPC 回调里自动切回发起请求的流 | `set_effective_context` |
| `proxy_done` | `done()` | `done` |

## gRPC

| 宿主调用 | moonproxy | Rust SDK |
|---|---|---|
| `proxy_grpc_call` | `dispatch_grpc_call(upstream, service, rpc, message, metadata?, timeout_ms?, callback) -> GrpcCall` | `dispatch_grpc_call` |
| `proxy_grpc_stream` | `open_grpc_stream(upstream, service, rpc, metadata?, handler) -> GrpcStream` | `open_grpc_stream` |
| `proxy_grpc_send` | `GrpcStream::send(message, end_of_stream?)` | `send_grpc_stream_message` |
| `proxy_grpc_close` | `GrpcStream::close()` | `close_grpc_stream` |
| `proxy_grpc_cancel` | `GrpcCall::cancel()`、`GrpcStream::cancel()` | `cancel_grpc_call` / `cancel_grpc_stream` |
| `proxy_get_status` | 回调里的 `GrpcCallResponse.status_code` / `status_message`、`on_close` 的两个参数 | `get_grpc_status` |

`upstream` 是 Envoy 里的 cluster 名，这个 cluster 要开 HTTP/2。消息是原始 protobuf 字节。请求结束时，它还没完成的 gRPC 调用和流由 SDK 取消；要长期保持的流从 root 的回调（如 `on_tick`）里打开。

## Foreign function

| 宿主调用 | moonproxy | Rust SDK |
|---|---|---|
| `proxy_call_foreign_function` | `call_foreign_function(name, arguments) -> Bytes`；宿主没有这个函数时抛 `NotFound` | `call_foreign_function` |

有哪些函数取决于宿主。Envoy 自带 `compress`、`uncompress`、`clear_route_cache` 等，用法见 [examples/deflate](../examples/deflate)。

## 属性、共享数据、队列

| 宿主调用 | moonproxy | Rust SDK |
|---|---|---|
| `proxy_get_property` | `get_property(path) -> Bytes?`、`get_property_string(path)` | `get_property` |
| `proxy_set_property` | `set_property(path, value)` | `set_property` |
| `proxy_get_shared_data` | `get_shared_data(key) -> (Bytes, Int32)?`（值和 CAS） | `get_shared_data` |
| `proxy_set_shared_data` | `set_shared_data(key, value, cas?)`；CAS 冲突抛 `CasMismatch` | `set_shared_data` |
| `proxy_register_shared_queue` | `register_shared_queue(name)` | `register_shared_queue` |
| `proxy_resolve_shared_queue` | `resolve_shared_queue(vm_id, name)` | `resolve_shared_queue` |
| `proxy_enqueue_shared_queue` | `enqueue_shared_queue(id, data)` | `enqueue_shared_queue` |
| `proxy_dequeue_shared_queue` | `dequeue_shared_queue(id) -> Bytes?` | `dequeue_shared_queue` |

## Higress 的 matchRules

不属于 ABI，在单独的 `higress` 包里，签名见 [higress/pkg.generated.mbti](../higress/pkg.generated.mbti)，用法见 [deploy.md](deploy.md#按路由域名或服务区分配置)。

| 函数 | 作用 |
|---|---|
| `@higress.Rules::parse(config, parse)` | 在 `on_plugin_start` 里解析 `defaultConfig` 和所有规则 |
| `Rules::get()` | 在 `on_request_headers` 里取当前请求适用的配置，没有则为 `None` |

## 指标、日志、时间

| 宿主调用 | moonproxy | Rust SDK |
|---|---|---|
| `proxy_define_metric` | `Metric::counter(name)` / `gauge` / `histogram` | `define_metric` |
| `proxy_increment_metric` | `Metric::increment(delta~)`，默认 1 | `increment_metric` |
| `proxy_record_metric` | `Metric::record(value)` | `record_metric` |
| `proxy_get_metric` | `Metric::value()` | `get_metric` |
| `proxy_log` | `log(level, msg)`、`log_info(msg)` 等；消息已是 UTF-8 字节时用 `log_bytes(level, msg)` | `log` / `info!` 等 |
| `proxy_get_log_level` | `log_level()` | `get_log_level` |
| `proxy_get_current_time_nanoseconds` | `current_time_nanos()` | `get_current_time` |
| `proxy_set_tick_period_milliseconds` | `set_tick_period_ms(ms)` | `set_tick_period` |
