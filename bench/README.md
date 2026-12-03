# 历史基准

以下为 0.1.2 前的历史记录，不是 0.1.2 的测试结果。

[run.py](run.py) 在同一个 Envoy v1.34（2 个 worker）里放三个监听器：不加插件、加 MoonBit 版 `http_headers`、加用官方 [proxy-wasm Rust SDK](https://github.com/proxy-wasm/proxy-wasm-rust-sdk) 写的同功能插件（[rust_headers](rust_headers)）。每个请求插件读取方法和路径写日志、给响应加一个配置里指定的 header；Envoy 用 `direct_response` 直接回复，不经过后端。wrk 2 线程 32 连接，每轮 10 秒，三种情况轮换顺序跑 5 轮，取中位数。下面是 CI 一次运行（GitHub Actions ubuntu-24.04 runner）的结果：

| plugin | req/s（中位数） | 最小-最大 | 相对无插件 | p50 | p99 | 非 2xx | .wasm 体积 |
|---|---:|---:|---:|---:|---:|---:|---:|
| 无插件 | 43,528 | 42,897-44,591 | 100.0% | 0.71 ms | 1.19 ms | 0 | - |
| moonproxy（MoonBit） | 24,555 | 23,463-24,775 | 56.4% | 1.31 ms | 2.02 ms | 0 | 110.9 KiB |
| proxy-wasm Rust SDK | 30,403 | 30,001-30,881 | 69.8% | 1.03 ms | 1.71 ms | 0 | 185.3 KiB |

（提交 dd44691 的 CI 运行。另一次在较快 runner 上的运行：无插件 135,204、MoonBit 79,753（59.0%）、Rust 100,382（74.2%）req/s。）

GitHub 的 runner 之间速度相差可达 3 倍，绝对值没有可比性；可比的是同一次运行里三者的比值。按吞吐倒数估算，上表这次运行里插件给每个请求增加的时间 MoonBit 约 17.8 µs、Rust 约 9.9 µs，即 MoonBit 版的额外开销约为 Rust 版的 1.8 倍；MoonBit 版的 `.wasm` 体积约为 Rust 版的 60%。吞吐差距还没有做逐项剖析，是后续优化的重点。每次提交的结果都在 CI 的 benchmark 任务日志里。
