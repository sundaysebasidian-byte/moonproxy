# 与 Rust SDK 的性能对比

**每个请求的额外开销约为 Rust SDK 的 1.3 倍**（三次 CI 运行为 1.22、1.28、1.28 倍），`.wasm` 体积约为 46%。

[run.py](run.py) 在同一个 Envoy v1.34.1（2 个 worker）里放三个监听器：不加插件、加 MoonBit 版 [http_headers](../examples/http_headers)、加用官方 [proxy-wasm Rust SDK](https://github.com/proxy-wasm/proxy-wasm-rust-sdk) 写的同功能插件（[rust_headers](rust_headers)）。每个请求插件读取方法和路径写日志、给响应加一个配置里指定的 header；Envoy 用 `direct_response` 直接回复，不经过后端。wrk 2 线程 32 连接，每轮 10 秒，三种情况轮换顺序跑 5 轮，取中位数。

提交 9df8591 的内容在 GitHub Actions（ubuntu-24.04）上的三次运行，单位 req/s：

| 运行 | 无插件 | moonproxy | Rust SDK | 额外开销之比 |
|---|---:|---:|---:|---:|
| 1 | 76,877 | 51,213 | 54,541 | 1.22 |
| 2 | 42,222 | 28,067 | 30,265 | 1.28 |
| 3 | 135,629 | 93,673 | 100,474 | 1.28 |

额外开销之比 =（无插件 / moonproxy − 1）/（无插件 / Rust − 1）。GitHub 的 runner 之间速度相差可达 3 倍，不同运行的绝对值没有可比性，只比同一次运行里的三者。每次提交的结果都在 CI 的 benchmark 任务日志里。

## 比较的前提

两个插件的写法不完全对等，看数字时要知道：

- MoonBit 版用 `gen_exports.py --callbacks` 只导出用到的回调，Envoy 每个请求少调用插件 3 次。Rust SDK 总是导出全部回调。
- MoonBit 版读写 header 和日志用 `_bytes` 接口，不做 UTF-8 校验和转换。Rust 版用的是文本接口，会校验 UTF-8；Rust SDK 也有字节接口，这里没有用。
- 不用这两项的插件开销会更高。0.3.0 的 `http_headers` 两项都没用，12 次 CI 运行的中位数约为 1.9 倍。

## 0.1.2 之前的记录

提交 dd44691 的一次运行：无插件 43,528、moonproxy 24,555、Rust 30,403 req/s，额外开销约为 1.8 倍。
