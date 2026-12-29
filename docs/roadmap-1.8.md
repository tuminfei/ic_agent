# ic_agent v1.8.0 更新提案

2026-12-29 UTC · 基线 [v1.7.0 / 17e6559](https://github.com/tuminfei/ic_agent/tree/17e655971264e31fb50624163c7a4bca44d20d5d) · [Epic #105](https://github.com/tuminfei/ic_agent/issues/105) 已关闭 · [本地样本与测量方法](v1.7-evidence.md) · [发布前最终 CI](https://github.com/tuminfei/ic_agent/actions/runs/52501870242)

建议本期交付两条用户路径。离线设备签发一次更新，联网进程只提交一次，进程重启后仍可认证状态。应用开发者能从带类型的 Actor 发起有界异步查询。性能以稳定已发布路径为主，三个既有任务保留原编号，实验结果不承诺转为产品。以下接口名、工期与新增门槛均为提案。

已立项 [Epic #112](https://github.com/tuminfei/ic_agent/issues/112)。顺序为 #113、#97、#86、#114、#115、#116、#109。实施进度与限制见[验收记录](v1.8-evidence.md)。

## 上游核对与差距

| 参考 | 已核对能力 | Ruby v1.7.0 及取舍 |
|---|---|---|
| [Rust ic-agent 0.51.0](https://docs.rs/ic-agent/0.51.0/ic_agent/agent/struct.Agent.html) | query_signed、update_signed、request_status_signed、wait_signed | [已签名查询](../lib/ic_agent/signed_query.rb)可检查并提交。[Agent](../lib/ic_agent/agent.rb) 已有 submit_update、resume_update 和在线状态查询。缺少外部已签名更新和外部已签名状态读取的统一检查与提交契约 |
| [Rust ic-utils 0.51.0](https://docs.rs/ic-utils/0.51.0/ic_utils/interfaces/management_canister/struct.ManagementCanister.html) | 快照元数据和分段读写 | [导入](../lib/ic_agent/snapshot_import.rb)已交付。优先补真实大快照回环资源测试，无需重做 API |
| [Python icp-py-core 2.3.1](https://pypi.org/project/icp-py-core/2.3.1/) · [源码](https://github.com/eliezhao/icp-py-core/tree/v2.3.1/src) | 异步 Agent、Canister、异步 HTTP/2 与节点密钥缓存 | [QueryPool](../lib/ic_agent/async_query.rb) 已提供单次查询和取消，缺高层异步类型绑定。Python 异步路径逐次创建客户端，不能据此推断长连接吞吐。保留 Ruby 逐条认证 |
| [IC 接口规范 0.72.0](https://docs.internetcomputer.org/references/ic-interface-spec/changelog/) | 0.71 部署历史 args_hash，0.72 Wasm 导入 200、导出 1,100 的上限 | [部署](../lib/ic_agent/deployment.rb)和 [Wasm](../lib/ic_agent/wasm.rb) 已覆盖。保留历史空值、边界和超限测试。继续使用 v3 query/read_state、v4 call |
| [IC HTTPS 接口](https://docs.internetcomputer.org/references/ic-interface-spec/https-interface/) · [Rust 身份实现](https://docs.rs/crate/ic-agent/0.51.0/source/src/identity/info_aware.rs) | query 和 call 可带 sender_info，签发 canister 必须与发送者公钥绑定 | [现有签名校验](../lib/ic_agent/signing.rb)不提供该 canister 签名身份链。先做向量与兼容设计，不能把普通外部签名或用户传入的属性直接当作认证信息 |
| [ICRC-3 标准](https://github.com/dfinity/ICRC-1/blob/main/standards/ICRC-3/README.md) | icrc3_get_tip_certificate 和区块哈希链 | [Blocks](../lib/ic_agent/standards.rb) 已有区块遍历、归档回调。缺从认证链头反向核验区块的高层入口，列为后续独立模块 |

按 [Rust crate 索引](https://index.crates.io/ic/-a/ic-agent)、[ic-utils 索引](https://index.crates.io/ic/-u/ic-utils)和 [Python 发布元数据](https://pypi.org/pypi/icp-py-core/json)选择稳定版本。三者及 IC 规范与上期基线相同。这里比较已发布接口，未重跑语言间性能测试。[管理接口](https://docs.internetcomputer.org/references/ic-interface-spec/management-canister/)中的调用方、权限与 cycles 条件需要逐项核实。阈值 P-256 与本地 P-256 身份是不同能力，不作为通用外部调用开放。

## 实施顺序与验收

### 1. P0 · 上游追踪与可复现测量（2–3 人日）

- 更新 [周检来源](protocol/upstream.json)、[流程](protocol/README.md)和生成报告测试。新增 Python 包及源码摘要，固定 IC 规范版本，Rust 和 Python 作为活跃 SDK 对照，旧语言向量仅作历史回归。保留 [互操作夹具](../test/interop/README.md)。联网获取与离线 SDK 测试分开。
- 为[现有耗时事件](../lib/ic_agent/instrumentation.rb)补充排队、连接池等待、建连、编码和认证状态读取。默认关闭，禁记信封、参数、密钥和高基数身份标签。观察器异常不改变调用结果。区分父子阶段，避免重复累加。验收包含观察器关闭、开启与抛错。
- 固定 v1.7.0 对照及候选 SHA，分别报告 OS、CPU、Ruby、Bundler、后端、传输、负载、预热、失败分类、样本量与原始数据。主测关闭详细探针。另跑诊断组，记录 p50/p95/p99、吞吐、CPU、分配、GC 和进程峰值 RSS。

### 2. P0 · [#97](https://github.com/tuminfei/ic_agent/issues/97) 尾延迟与跨环境复测（3–5 人日）

四组本地 p95 已达标。1 MiB text 准备中位耗时 6.809 → 0.1535 ms。池化交替组 p99 为 6.700 → 8.842 ms，约增加 32%。该组每路径 2,000 条，尾部约 20 个样本，尚不能确定原因。

- 在 macOS 与 Linux 使用固定 counter.get、身份、预热和后端，对比旧 hex、已发布二进制路径与候选。默认和池化各跑独立进程每路径 ≥1,000 条、同实例交替每路径 ≥2,000 条。建议至少三轮并交换先后，报告各轮分位数及分布，不跨组平均。
- 先分离池等待、建连、GC、证书读取与验签，再按证据减少短命对象、字节复制或连接重建。[连接池](../lib/ic_agent/persistent_transport.rb) 的 50 ms 是有回调时的等待检查间隔，不能直接当作每次取连接的开销。
- 原门槛保持每组小请求 p95 回退 ≤5%，1 MiB 准备中位耗时下降 ≥50%。p99 为追踪指标，先复现再定硬门槛。核对字节、请求 ID、返回结构和丢包仅提交一次。回退新增优化不删除兼容入口。

### 3. P0 · [#86](https://github.com/tuminfei/ic_agent/issues/86) 同批认证读取实验（限 2–3 人日）

v1.7.0 并发 4 下默认和池化每条 HTTP 分别 1.807 和 1.648，p95 只下降约 5.4% 和 4.3%。达到每条 1.5 次至少还需每千条减少 307 和 148 次。已有在途窗口诊断仍需 713 和 619 次状态读取，超过每千条 500 次预算。

- 先用现有 8,000 条诊断样本回放新的调度假设。只考虑同批、同身份、同根、同有效路由及相同认证路径的并发在途读取。禁止人为等待、跨批缓存和共享验签结论。若模型仍超过预算，记录停止原因，保留逐条认证。
- 可行时再做默认和池化、并发 1/4/8/16、开关正反序，每档 ≥1,000 条。两种传输各自在并发 4 时 HTTP/条 ≤1.5、p95 降低 ≥15%，串行回退 ≤5%。通过后才验证混合目标、根与身份隔离、密钥轮换、缺证明、取消与资源释放。独立认证复核通过后再考虑默认关闭的入口。

### 4. P0 · 已签名状态读取和等待（4–6 人日）

先做只读恢复。建议 sign_request_status、request_status_signed、wait_signed，复用 [UpdateReceipt](../lib/ic_agent/update_receipt.rb) 与现有证书校验。固定时钟、一次性身份和 Rust 独立请求向量。

- 只接受指向单个原始更新 ID 的 request_status 路径。分别保存原更新 ID 和 read_state 信封自身的 ID。核对发送者、有效路由、委托、有效期和根。不得在一个 read_state 合并多个更新 ID。
- 等待受单调总预算和信封有效期约束。过期后要求同身份的新状态签名，禁止切换到接收方身份。已确认回复、拒绝、done、尚未知与证明缺失可区分。覆盖错误根、过期、取消、缺证明和二次等待，全部路径更新提交计数为零。

### 5. P0 · 离线签名更新及一次提交（5–7 人日）

建议 sign_update、inspect_signed_update、submit_signed_update。首版限普通 canister，排除管理路由和资产专用快捷入口。沿用 v4 call、同步证书和 202 回执。先通过第 4 项。若恢复链未通过，整项延期。

- 固定身份、目标、有效路由、方法、参数摘要、nonce、有效期和请求 ID。调用方提供独立预期值，禁止只信任信封描述。校验失败零发送，短期委托、过期和错目标均有负例。日志、异常及 inspect 不暴露签名材料。
- 网络发送前持久化最小恢复记录。发送后断线、超时或进程退出时，只按原 ID 恢复状态，不自动重发或切换端点重试。记录只能支持对账，不能承诺全局恰好一次执行。
- Rust 互操作、两次独立 PocketIC 回环、跨进程恢复、200/202、拒绝、丢回复与并发重复提交测试。验证同一恢复记录只触发一次发送及一次计数器增长。签名、认证和写入独立复核后才开放。

### 6. P1 · 带类型的异步只读查询（3–5 人日）

复用 QueryPool、CallOptions 与同步解码，先做显式 Actor 查询入口，生成客户端按同一契约适配。不自动给任意 DID 方法添加后缀。保留同步接口和现有更新回执。

- 两个服务同名异签名方法、Ruby 保留名、非查询拒绝、嵌套类型和 blob 与同步返回一致。排队计入预算，覆盖取消、队列满、关闭超时和异常脱敏。
- 对照 query_many 做同负载测试，核对认证次数、线程退出与连接归还。增加异步读、离线更新与跨进程状态恢复三个示例。AI 应用只展示模拟任务状态读取。

### 7. P1 · [#109](https://github.com/tuminfei/ic_agent/issues/109) HTTP/2 传输实验（限 2–3 人日）

[原实验](../test/http2/README.md)并发 8/16 吞吐分别从 1108 降至 975、2093 降至 1797 请求/秒。并发 8 的波次 p95 从 8.812 升至 9.505 ms，回退约 7.9%。

- 保留本地 TLS 5 ms、同预热、每协议每档 ≥64 波，记录 ALPN、连接数、流并发与排队。增加同一客户端 HTTP/1.1 与 HTTP/2 对照，分离客户端实现和协议差异。再与 SDK 预热池对比。
- 并发 8、16 均要求吞吐提升 ≥15%、p95 回退 ≤5%。断流、超时、关闭与未知写入不重发必须通过。未达标保留实验，不增加运行依赖。

## 范围与发布条件

- 核心 1–5 项估算 16–24 人日，全部 7 项 21–32 人日，未含外部复核和 CI 排队。#86、#109 的限时实验允许以证据结束，未满足启用门槛继续开放。时间紧先延后 HTTP/2 和高层异步，保留签名恢复验收。
- 另列候选研究，未计入以上工期。sender_info 先验证合法 canister 身份链及属性绑定，错误签发者、过期或错误根必须拒绝。ICRC-3 先明确链头证明、归档分页、缺块和父哈希不符的错误语义。大快照需在真实 PocketIC 记录网络、分段内存和恢复成本。原生 Candid 加速等 CPU 分析证明必要后再评估。
- 沿用 Ruby 3.4、4.0、4.1 的既有 CI 覆盖，纯 Ruby 与可选原生认证分开。按 [AGENTS.md](../AGENTS.md) 和 [验收方案](../ACCEPTANCE.md) 跑禁网双种子、独立安装、旧版兼容、RBS、生成客户端和跨平台 CI。PocketIC 限回环。同步英文指南、示例、迁移和变更记录。
- 回退时停发写入、排空查询池，保留原身份、根、路由、请求 ID 和恢复进程。旧版不能解释新记录时，先用对应版本对账。不得清空记录后重新发送。
