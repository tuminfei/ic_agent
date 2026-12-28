# ADR-0002 — Agent 的并发、更新回执和连接复用

- 提议中 · 2026-12-28 · Codex · 待维护者评审
- 关联 [#21](https://github.com/tuminfei/ic_agent/issues/21) 的 ICP-009、011、012、013 和 [#42](https://github.com/tuminfei/ic_agent/issues/42) 的 ICP-035。无实现 PR，未指定版本，不替代现有契约。
- 观察基线 1e394fda9c7d216ae844ab3ac9f02f356fcfcbb2。另读 [#45 的 Updates](https://github.com/tuminfei/ic_agent/blob/b9a0410fab8781c1920810f9db5716d332af38eb/lib/ic_agent/protocol/updates.rb)，该 PR 已于开发期间合入 main。

## 建议与依据

保留默认同步 API。优先支持一次提交、可恢复等待和有限并发查询。HTTP 提交本身仍可阻塞，只有交给执行器或兼容的调度器才能让调用线程立即返回。先提供显式回执，再按实际工作负载决定是否增加 Future 和 Fiber 适配器。

| 参考 | 借鉴点 | Ruby 取舍 |
| --- | --- | --- |
| [DFINITY ic-agent 0.51.0](https://github.com/dfinity/agent-rs/blob/775186dc572d874418ce87e5e9890e706bc5b836/ic-agent/src/agent/mod.rs) | UpdateCall 可得到回复或待轮询 ID，也能 call_and_wait。HTTP 并发许可、带抖动的退避、子网信息缓存各自独立 | 复用回复分支和并发预算。保留本项目的单调总期限和认证策略 |
| [Aviate Labs agent-go 的请求构造](https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/agent.go#L119-L157)、[更新](https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/call.go#L14-L61)、[查询](https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/query.go#L18-L34) | 每次请求携带上下文，HTTP 与轮询均能响应取消。调用方控制并发 | 将期限和取消作为调用参数，避免全局状态。取消本地等待不代表链上撤销 |
| [Ruby Fiber 调度接口](https://docs.ruby-lang.org/en/master/Fiber/Scheduler.html) | 调度器可接管支持的 I/O 和 sleep | 不在 SDK 中设置全局调度器。先测试现有适配器在 DNS、TLS、读写及超时下能否让出执行权 |

## 当前证据

[Agent](../../lib/ic_agent/agent.rb) 的 update_raw 负责签名、提交、处理同步证书、轮询与解码。低层 submit 要求传入已签名信封，wait 返回状态数组，无法直接替代高层调用。timeout 为零仍提交一次。此时若收到空 202，现有入口抛出带原 ID 的未知结果异常。#45 已分离请求和响应模块，应基于其协议边界复用逻辑。

在 Linux ARM64、Ruby 4.1.0、Bundler 4.1.4、Docker --network none 下，先执行 ruby test/offline_test.rb，五个拦截检查通过。以下为一次性离线探测，无真实写入。

1. 使用匿名身份，固定 get_expiry_date，传入计数型 nonce_factory。对同一 canister、方法、参数执行两次 update_raw，timeout 为零。桩返回两个空 202。两次均带回提交时的 ID，但不同 ID 只有 1 个，工厂调用 0 次。当前过期时间按秒截断，独立调用可能无法区分。[IC 请求规范](https://docs.internetcomputer.org/references/ic-interface-spec/https-interface/) 允许最多 32 字节的 nonce。上线前必须区分新的业务意图与恢复既有请求。
2. 对 Client#query 注入每次等待 20 ms 并原样返回二进制 body 的传输桩。24 次独立读取，预热一次，五轮中位数如下。只测调用线程重叠等待，不含真实连接、签名、证书或解码。

| 工作线程 | 1 | 4 | 8 |
| --- | ---: | ---: | ---: |
| 24 次读取耗时（毫秒） | 507.58 | 134.98 | 67.45 |

## 分阶段实施与验收

### P0 · 请求身份和期限

- 在请求构造时固定 sender、签名器、路由、验证配置和返回类型。保留旧 setter，但不得让在途操作切换身份或信任根。明确外部签名器和 nonce 工厂的并发契约。
- 先接通显式工厂并校验二进制长度。每次独立更新仅生成一次 nonce。默认随机 nonce 会改变请求 ID 和去重行为，需独立评审、跨 SDK 固定向量和迁移说明。业务去重仍按具体接口处理。
- 将排队、签名、HTTP、只读重试、证书读取和等待纳入同一单调期限。传输层每一步使用剩余预算。保留旧 timeout: 0 语义，不用它代替异步提交。排队过期须零提交。
- 验收同秒两次独立更新可区分，断连后按原 ID 恢复且总提交次数为 1。更换身份、错误根、过期证书和回调异常均不得绕开验证或泄漏信封。

### P1 · 回执与可恢复等待

以下均为拟议接口，现有 gem 中不可调用。

```ruby
receipt = agent.submit_update(canister_id, method, arg_hex, returns, effective_id)
result = receipt.wait(timeout: 30)
```

- 提交只发一次 call。200 已认证回复直接保存终态，wait 不再出站。202 保存待查状态。网络结果不明保留原 ID 和有效路由，禁止自动提交第二次。明确区分非复制拒绝、已认证拒绝、认证失败、结果已清除。
- 允许新进程用原身份、网络配置、有效目标、二进制 ID 和返回类型恢复查询。公开回执不保存原始签名信封。持久化前单独设计版本化字段和 ID 文本编码。等待超时、取消和再次等待均不得丢失 ID。
- 旧 update_raw 与新入口共用状态转换。同步路径维持原来的总期限。保留位置参数、hex 输入、字符串键、Actor 返回形状和错误类型。回放 U1–U5，加测两个等待者共享终态和取消其中一个。

### P1 · 查询并发与 HTTP

- [Client](../../lib/ic_agent/client.rb) 当前只读重试立即进行。[HttpTransport](../../lib/ic_agent/http_transport.rb) 持有 Faraday 对象，锁定的 faraday-net_http 3.5.0 按请求建立 Net::HTTP 会话。先比较持久连接池与现有适配器，确认连接归还、故障替换和关闭行为。切换后继续禁止写入自动重试。
- 首个高层入口建议为只读 query_many，显式限制并发，按输入索引返回结果或错误。只允许声明为 query 或 composite_query 的 Actor 方法。限制等待队列、连接和实际在途请求。轮询 sleep 期间释放 HTTP 许可。只读 429/503 退避带抖动并尊重剩余期限。
- 在普通 Ruby 中优先接受调用方提供的有界执行器，避免每请求创建线程。高并发 Fiber 使用者可以选配适配器。若只需在 Rails 请求结束后继续等待，优先用持久化作业和回执，进程内 Future 不能保证重启恢复。

### P2 · 减少重复工作

- 默认验证查询会额外读取子网证书。先合并同一网络、根、有效目标、身份和验证策略下同时发生的相同读取，再独立评审缓存期限、路由授权和密钥轮换。逐条验证响应签名、时间和请求 ID。缓存失效必须重新获取并验证，验证失败直接报错。
- [Interface](../../lib/ic_agent/interfaces.rb) 重复加载 JSON 和构造签名。优先测按接口复用不可变描述符。Actor 已在构造时编译 DID，仅在大量重建 Actor 的场景评估有界缓存，防止跨实例共享可变类型。先复用 #45 的二进制编解码。
- 记录排队、连接、传输、验证、解码、轮询次数和延迟分位数。不得记录参数、原始签名内容或身份材料。用本地 PocketIC 在并发 1、4、8、16 下分开测已验证查询、即时更新、延迟更新和混合读写。比较吞吐、p95、p99、内存、线程、连接以及每次操作的 HTTP 次数。确认调用顺序、失败索引、零重复提交和无资源泄漏后再决定默认值。

## 兼容与回退

按独立变更交付，先锁定调用契约，再加回执、并发读取、连接池和可选缓存。每次变更更新 RBS、示例、迁移与离线双种子验证。签名、认证和资产行为交独立评审。维护者在行为不一致、出现重复写入或资源泄漏时关闭新增执行器和缓存，停止接收新工作，保留在途更新原 ID 并完成对账。回退后继续离线保护和原验证策略。
