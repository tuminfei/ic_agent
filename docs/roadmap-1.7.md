# ic_agent v1.7.0 更新提案

2026-12-29 UTC · 基线 [v1.6.0 / bff53ee](https://github.com/tuminfei/ic_agent/tree/bff53ee25290417bdacf940c0a365bee7ef41c68) · 已关闭 [Epic #95](https://github.com/tuminfei/ic_agent/issues/95)。已立项 [Epic #105](https://github.com/tuminfei/ic_agent/issues/105)，按 #106、#97、#86、#107、#108、#109、#110 实施。沿用 [#97](https://github.com/tuminfei/ic_agent/issues/97) 和 [#86](https://github.com/tuminfei/ic_agent/issues/86) 原编号和验收线。

建议先稳定小请求，再完成快照导入。异步查询和离线签名先各验证一个可独立使用的场景。新入口均为可选，保留 Ruby 3.4、4.0、4.1 的既有矩阵、默认轮询、逐条认证和旧 hex 适配。

本地实验结果、未达标项目和发布前检查见[验收记录](v1.7-evidence.md)。

## 上游对照

| 来源 | 已核对的能力 | Ruby v1.6.0 与决策 |
|---|---|---|
| [Rust ic-agent 0.51.0](https://docs.rs/ic-agent/0.51.0/ic_agent/agent/struct.Agent.html) | 异步调用、query_signed、update_signed、request_status_signed 和 wait_signed | [Agent](../lib/ic_agent/agent.rb) 有签名、端点和更新回执，缺统一的已签名请求检查与发送入口。先做查询，更新只设计恢复契约 |
| [Rust ic-utils 0.51.0](https://docs.rs/ic-utils/0.51.0/ic_utils/interfaces/management_canister/struct.ManagementCanister.html) | 快照元数据及数据读写 | [管理写入](../lib/ic_agent/management_writes.rb) 已支持创建、列举、下载、加载、删除。[接口定义](../lib/ic_agent/interfaces/ic.json) 有上传方法，缺上传回执、分段校验与续传 |
| [Python icp-py-core 2.3.1](https://pypi.org/project/icp-py-core/2.3.1/) · [源码标签](https://github.com/eliezhao/icp-py-core/tree/v2.3.1/src) | Agent 和动态 Canister 提供异步调用。客户端异步方法逐次创建启用 HTTP/2 的 httpx.AsyncClient。还提供节点密钥缓存与细分错误 | [QueryBatch](../lib/ic_agent/query_batch.rb) 已有有界线程批处理，缺单次异步等待接口。[连接池](../lib/ic_agent/persistent_transport.rb) 使用 Net::HTTP。先评估单请求并发与连接共享；跨批密钥缓存不纳入 #86 |
| [IC 接口规范 0.72.0](https://docs.internetcomputer.org/references/ic-interface-spec/changelog/) | 0.71 的部署 args_hash、0.72 的导入 200 和导出 1,100 上限 | [Deployment](../lib/ic_agent/deployment.rb) 与 [Wasm](../lib/ic_agent/wasm.rb) 已覆盖。保留旧历史缺哈希、边界值及超限回归，无需重复开发 |
| [管理接口](https://docs.internetcomputer.org/references/ic-interface-spec/management-canister/) | 控制器可通过 ingress 上传快照。list_canisters 限子网管理员，canister_metadata 管理调用限 canister | 区分认证树读取和管理调用。保留 SystemState 元数据与指标路径。不得把实验性 subnet_metrics、阈值 P-256、flexible_http_request 当作普通 Ruby 外部调用 |

Python 对照采用 [icp-py-core 源码包](https://pypi.org/pypi/icp-py-core/2.3.1/json)，SHA-256 为 `b9148fb5f23923eeacfee638426d6baf207b32225b0dbfac2b01893f1ca87dfd`。已核对源码，未运行 Python 基准。[ic-py 1.0.1](https://pypi.org/project/ic-py/1.0.1/) 仅作历史参考。Rust 版本按 [crate 发布](https://crates.io/crates/ic-agent/versions) 选择。后续新增对照以 Rust、Python 为主，保留既有历史夹具。

[网络看板采样](https://ic-api.internetcomputer.org/api/v3/subnets)共 41 个子网。按各自 replica_versions 中 executed_timestamp_seconds 最新记录分组，40 个使用 [9d7a33f](https://github.com/dfinity/ic/blob/9d7a33f0c51d4e5a6d2cc6832e20944fd85abc24/packages/ic-management-canister-types/tests/ic.did)，1 个使用 [7a4b215](https://github.com/dfinity/ic/blob/7a4b215330c455badfad2721089dc71363babffa/packages/ic-management-canister-types/tests/ic.did)。两份 ic.did 与[仓库锁定值](protocol/interfaces.json)一致，SHA-256 为 `1e2a1287fd9c07a8939fdf70a28b3be71765f2babbb15cd40b3f7f5c20a8e27f`。此采样仅用于选择测试版本，不能证明端点启用或授权。集成基线沿用 [PocketIC 16.1.0](https://github.com/dfinity/pocketic/releases/tag/16.1.0)。

## 性能证据和决策

以下为历史样本重算与 [PR #104](https://github.com/tuminfei/ic_agent/pull/104) 复测记录，未运行新版本基准。时延单位 ms。按每组全部样本排序，p95 取第 ceil(0.95 × n) 项，最终验收用未舍入值。

### #97 · 先隔离传输与编码

[开发期独立进程样本](benchmarks/1.6.0-typed.jsonl)每组 1,000 条。hex → binary 后每条分配对象数默认从 3,849 降到 3,824，池化从 3,679 降到 3,654。池化每条 CPU 时间却从 2.847 升到 3.598 ms。样本不足以归因。1 MiB text 编码阶段 9.714 → 0.291 ms，不能外推到端到端。

| #104 修复后复测 | 旧路径 p95 | 新路径 p95 | 变化 |
|---|---:|---:|---:|
| 独立进程，池化 | 26.497 | 29.675 | +12.0% |
| 同实例交替，默认 | 25.860 | 28.265 | +9.3% |
| 同实例交替，池化 | 25.138 | 24.449 | −2.7% |

以 v1.6.0 新路径作回归基线，同时保留旧 hex 对照。固定 counter.get、身份、后端、预热和端点。依次测离线编码、回环 HTTP 替身、PocketIC 全链路。将参数准备、连接池等待、发送、read_state、验签、解码分别计时。先验证重复构造类型表、二进制复制、连接等待与 GC 对尾延迟的贡献，每次只改一项。仅在证实有效后复用按 Actor 隔离的不可变类型描述，不缓存调用参数或请求 ID。

### #86 · 优先判定能否达到目标

[原始 16,000 条样本](benchmarks/1.6.0-workers.jsonl.gz)来自版本字段仍为 1.5.0 的实验工作区，PocketIC 16.0.0、原生 BLS。按 transport、workers、experiment 分组，每组四轮各 250 条。HTTP 为开启后总次数除以条数，关闭时均为 2。

| 并发 | 默认 HTTP/条 | 默认 p95 关 → 开 | 池化 HTTP/条 | 池化 p95 关 → 开 |
|---:|---:|---:|---:|---:|
| 1 | 2.000 | 22.32 → 32.66 | 2.000 | 26.33 → 19.62 |
| 4 | 1.716 | 69.64 → 72.02 | 1.629 | 90.32 → 67.38 |
| 8 | 1.548 | 132.62 → 125.93 | 1.467 | 137.37 → 137.02 |
| 16 | 1.438 | 214.37 → 154.49 | 1.383 | 166.01 → 139.96 |

并发 16 的收益不能代替并发 4 验收。每条一次 query、最多共享一次 read_state 的模型下，并发 4 每千条还需减少默认 216、池化 129 次 HTTP。先在当前版本采集同目标查询完成与认证读取起止时间，按真实重叠窗口估算可共享上限。若该时序下理论节省不足 500 次/千条，停止当前调度方案，公布分布并保持开放。禁止人为等待、跨批缓存或复用验签结论。

## 建议实施顺序和验收

工期按单人开发估算，不含独立审查及 CI 排队。P0 合计 14–21 人日。P1 按顺序择项，全部实施共 25–38 人日。

| 顺序 | 优先级与模块 | 工作量 | 实施与通过条件 |
|---|---|---:|---|
| 1 | P0 · ICP-078 上游与测量基线 | 2–3 | 在 test/interop 固定 Rust、Python 版本和摘要。独立生成空参数、Unicode、整数、嵌套 opt/vec、record、blob、拒绝及固定时钟请求 ID 夹具。分别核对原始字节和解码语义，记录合法编码差异。每例独立报告，未执行项标阻塞 |
| 2 | P0 · ICP-072 / #97 | 4–6 | 默认、池化各跑独立进程每路径 ≥1,000 条、同实例交替每路径 ≥2,000 条。小请求各组 p95 回退 ≤5%，1 MiB 参数准备中位耗时降低 ≥50%。若失败撤回新增优化，保留已发布兼容入口与原任务 |
| 3 | P0 · ICP-065 / #86 限时实验 | 2–3 | 两种传输并发 1/4/8/16 分别开关正反序，每档 ≥1,000 条。各自并发 4 HTTP ≤1.5 且 p95 降低 ≥15%，串行回退 ≤5%。达标再测混合目标、身份与根隔离、密钥轮换、错误目标、缺证明、超时取消与资源释放。独立认证复核通过后才考虑默认关闭的入口 |
| 4 | P0 · ICP-079 快照导入 | 6–9 | 在 Management 增加 upload_canister_snapshot_metadata、upload_canister_snapshot_data 和 IO 分段导入。只对上传创建的快照写入。验证模块、堆、稳定内存和 chunk store 的长度、偏移与摘要。使用独立 PocketIC 实例完成导出、上传、读回比对。覆盖短读、越界、重复分段、拒绝、响应丢失和跨进程继续。峰值内存随分段大小受控 |
| 5 | P1 · ICP-080 异步只读查询 | 4–6 | 建议 Agent#query_async 返回可等待和取消的句柄，复用 CallOptions、认证和连接池。限制工作线程、等待队列和关闭时间。队列满、超时、取消与调用方异常均可观察。与 query_many 同负载对照并验证无线程、连接泄漏。更新继续使用 submit_update 和原回执 |
| 6 | P1 · ICP-081 HTTP/2 实验 | 2–4 | 独立可选适配器，用支持 ALPN 的本地端点核对实际协议与连接复用，覆盖多路复用、断流、超时和关闭。与预热 HTTP/1.1 池对照，建议并发 8/16 吞吐提升 ≥15%、p95 回退 ≤5% 方可纳入。禁止自动重发未知状态写入。未达标仅保留实验数据 |
| 7 | P1 · ICP-082 离线签名查询 | 5–7 | 先定义只读查询的检查与提交契约。比对 Rust 独立向量，绑定发送者、目标、有效路由、方法、参数摘要、过期时间和请求 ID。检查失败零发送，响应照常认证。覆盖委托、错目标、过期和日志脱敏。独立签名与认证审查后再开放 |

### 快照导入与回退约束

- 首期仅新建，预先展示字节量和存储成本风险。目标、发送者、有效路由、源摘要、快照 ID、分段范围和原始请求 ID 写入恢复记录。原始快照内容、签名信封与密钥不写入日志。
- 响应丢失后按原 ID 查询，结果不明时停止并返回恢复记录。仅在核实状态后继续下一段。不得隐式覆盖、加载、删除或清空共享块。加载须单独显式操作，并在一次性实例验证。若规范或实例不支持某种段，明确拒绝，禁止报告全量成功。
- 新功能分别可撤回。默认恢复逐条认证、同步查询和既有 HTTP 传输。未决操作保留原始身份、路由与请求 ID。无论是否达标，#86 和 #97 只按各自证据关闭。

### 配套交付

- 在现有 11 个示例上按实际交付增加快照导入、异步取消、离线签名查询。AI 示例继续使用模拟应用，可复用异步只读场景展示任务状态。推理、工具执行与计费不进入 SDK。
- 每次性能报告记录 SHA、OS、CPU、Ruby、Bundler、验证后端、传输、夹具、样本量、失败分类和原始数据。报告 p50/p95/p99、吞吐、CPU、分配、GC、独立进程峰值 RSS，区分 RSS 快照。主测关闭详细探针，另跑诊断组。
- 按[验收方案](../ACCEPTANCE.md)复核禁网双种子 17/91、跨平台 CI、纯 Ruby 和可选原生后端、RBS、生成客户端、英文指南、迁移及独立安装。PocketIC 只跑回环。跨语言比较专注协议兼容，不用不同语言的默认配置宣称性能领先。
- 后续再评估已签名更新与离线状态等待、全量异步 Actor、原生 Candid 加速。先收集实际调用场景与分阶段 CPU 数据，避免引入无收益的原生依赖。
