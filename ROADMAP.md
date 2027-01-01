# ic_agent 1.0 实施方案

[v1.15.0 开发计划](docs/roadmap-1.15.md) · [Epic #201](https://github.com/tuminfei/ic_agent/issues/201) · [待验收 #200](https://github.com/tuminfei/ic_agent/issues/200) · [本地证据](docs/v1.15-evidence.md)

[v1.14.0 实施与验收](docs/roadmap-1.14.md) · [Epic #191](https://github.com/tuminfei/ic_agent/issues/191) · [本地证据与缺口](docs/v1.14-evidence.md)

[v1.13.0 实施计划](docs/roadmap-1.13.md) · [Epic #175](https://github.com/tuminfei/ic_agent/issues/175) · [阶段验收](docs/v1.13-evidence.md)

当前发布基线为 [v1.12.0](https://github.com/tuminfei/ic_agent/releases/tag/v1.12.0)。[v1.12.0 计划](docs/roadmap-1.12.md) 对应 [Epic #158](https://github.com/tuminfei/ic_agent/issues/158)，承接 #97、#86、#109。历史方案见 [1.11](docs/roadmap-1.11.md) 和 [1.10](docs/roadmap-1.10.md)。

历史方案见 [1.x](docs/roadmap-1.x.md)、[DID 解析器](docs/did-epic.md)、[Agent 并发](docs/agent-epic.md) 和 [1.1.0 之后的 Rust / Go 对齐提案](docs/sdk-parity.md)。

[总议题 #19](https://github.com/tuminfei/ic_agent/issues/19) · [验收方案](ACCEPTANCE.md) · [AI 协作](AGENTS.md)

2026-12-27 规划基线为 4f29e81 / 0.2.1。保留单 Gem ic_agent、IcAgent 命名空间和 MIT 许可。下表是计划，完成状态以 GitHub 子议题的勾选和证据为准。版本号表示内部验收节点，不自动发布。Rails、MCP、独立 Gem、硬件钱包和通用代码生成留待后续。

## 执行顺序与责任

1. 先做 ICP-006 → 003 → 007。当前 spec 含真实网络与转账调用，隔离前禁止直接跑完整套件。旧环境无法启动时记录缺口，不能用新实现输出替代基线。
2. 按以下章节顺序验收。表中前置只列同一阶段，横线表示上一阶段通过后即可开始。优先 P0，P1 同样纳入本次验收。一个任务一个可独立回退的 PR，跨层工作先提交契约和夹具。
3. 实施者提交测试、变更与复现记录。复核者核对协议、兼容性和负例。维护者确认阶段通过，再勾选子项并关闭对应议题。受阻时标明失败命令、影响范围和解除条件，继续无依赖的工作。
4. 估算共 39–74 人日，按章节顺序分别为 4–7、8–15、8–15、4–7、5–10、3–6、5–10、2–4。完成原生扩展试编译和首批证书样本后重估。

## 模块迁移策略

先用旧公开入口包装新组件，再迁移内部调用。客户端只管传输，Protocol 负责 CBOR、路由和请求生命周期，Agent 协调 Identity 与 Certification。Candid 独立加载，Actor 依赖服务描述和 Agent，标准接口依赖 Actor。旧接口移除前写出替代示例、警告期和行为差异。验证失败不能回退到未验证路径。

每次协议变更先固定[接口规范](https://docs.internetcomputer.org/references/ic-interface-spec/)、[变更记录](https://docs.internetcomputer.org/references/ic-interface-spec/changelog/)、[Candid](https://github.com/dfinity/candid) 或相应 ICRC/DID 的来源、日期、修订与摘要。初始对照为 [Rust ic-agent](https://crates.io/crates/ic-agent) 0.51.0、[JS core](https://github.com/dfinity/icp-js-core/releases) 6.1.5、[ICP CLI](https://github.com/dfinity/icp-cli/releases) 1.11.0 和 [dfx](https://github.com/dfinity/sdk/releases) 0.33.1。实施时复核，CLI 只用于工具链。每周汇总上游差异，每月核对标准与 DID，每季度回看平台与性能，变更需经 PR 验证。

## [[0.3.0] Ruby 4.1、离线基线与工程环境](https://github.com/tuminfei/ic_agent/issues/20)

| 任务 | 前置 | 实施与产物 |
|---|---|---|
| ICP-006 P0 建立 AGENTS、决策和上游跟踪流程 | — | 校对 AGENTS 与本计划，补决策模板、规范版本台账和每周差异报告流程。相同来源和版本去重，只提建议 |
| ICP-003 P0 隔离公网和真实 transfer | 006 | 盘点 spec 中默认 Client、transfer、NFT 和系统状态调用。先在加载前阻断公网，再迁移到桩或本地组，禁止加载期请求 |
| ICP-007 P0 固定旧 API 行为与样本 | 003 | 以 4f29e81 为基准冻结 Principal、Identity、Candid hex、Agent 位置参数、Canister 和 SystemState 行为。区分缺陷与兼容承诺 |
| ICP-002 P0 整理依赖并验证原生扩展 | 007 | 逐一编译 13 个运行依赖，优先 CBOR、BLS、Ed25519、secp256k1。运行依赖归 gemspec，开发工具归 Gemfile，补齐平台锁 |
| ICP-001 P0 统一 Ruby 4.1 与最低版本 3.4 | 002 | 修改 .ruby-version、gemspec 和安装指南，固定开发版 4.1.0，声明最低 3.4.0，记录 Bundler 选择 |
| ICP-004 P0 建立三版本 CI 与消费者安装测试 | 001 | 新增 PR 流水线和 Rake 入口，分组执行离线测试、兼容性、构建和消费安装。发布与 PR 权限分开 |
| ICP-005 P1 Docker 构建与环境对齐 | 001 | 更新 Dockerfile，统一 Ruby、Bundler 和原生构建工具，验证无 .git 上下文的包文件清单 |

## [[0.4.0] HTTP v3/v4、身份与证书验证](https://github.com/tuminfei/ic_agent/issues/21)

| 任务 | 前置 | 实施与产物 |
|---|---|---|
| ICP-008 P0 统一异常 | — | 将网络、协议、解码、拒绝、验证、超时及未知结果纳入 IcAgent::Error，维护旧异常映射 |
| ICP-009 P0 分离二进制 HTTP 传输 | 008 | 抽离 Faraday 适配器，返回 status、headers、二进制 body。连接与读取分别超时，限制只读重试 |
| ICP-013 P0 身份、委托和签名适配 | 008 | 拆分匿名、Ed25519、secp256k1、委托和 PEM。保留旧构造器，明确外部 signer 契约，隔离助记词依赖 |
| ICP-012 P0 校验证书、分片范围与查询签名 | 008 | 分离根密钥、委托、状态树和时间策略，验证查询签名及认证数据。兼容旧范围与分片范围，同步更新 system_state |
| ICP-010 P0 切换端点并区分 subnet | 009,012,013 | 集中路由。Query 和 read_state 用 v3，call 用 v4，status 保持 v2。按规范限制 subnet 方法，隔离旧接口 |
| ICP-011 P0 统一同步更新与轮询 | 010 | 分离 submit、wait 和结果解码。使用单调时钟、总期限和同一 request_id，保留 update_raw 包装 |
| ICP-014 P0 建立 PocketIC 集成环境 | 009,011 | 锁定 PocketIC、测试 Wasm 和 DID 摘要。仅监听本地，隔离实例，测试后销毁。集成接入 CI |

## [[0.5.0] Candid 类型、DID 与 Actor](https://github.com/tuminfei/ic_agent/issues/22)

| 任务 | 前置 | 实施与产物 |
|---|---|---|
| ICP-015 P0 拆分类型表与递归类型 | — | 从 candid.rb 抽离基础、复合、递归类型和类型表，明确定义字段编号、opt 与 Ruby 映射 |
| ICP-016 P0 分离二进制编解码并兼容 hex | 015 | 拆分 Encoder/Decoder，提供字节入口，保留 hex 适配。为长度、深度和输入大小定义限制 |
| ICP-017 P1 统一 DID 解析与来源 | 015 | 清点 AST 多版 grammar，统一入口。按显式 DID、版本缓存、公开元数据、旧接口顺序解析，记录来源 |
| ICP-018 P0 隔离 Actor 实例及旧 Canister 适配 | 016,017 | 把类级动态方法改为实例级映射。按 DID 模式派发 Query 和 Update，处理保留名，兼容 Canister |

## [[0.6.0] ICRC-1/2 与系统 Canister](https://github.com/tuminfei/ic_agent/issues/23)

| 任务 | 前置 | 实施与产物 |
|---|---|---|
| ICP-019 P0 ICRC-1 与旧 ICP Ledger | — | 固定 Ledger DID，定义 Account、Subaccount、整数金额和业务错误。保留旧 ICP Ledger 接口 |
| ICP-020 P0 ICRC-2 授权和代扣 | 019 | 实现 approve、allowance 和 transfer_from，明确授权过期和预期额度冲突 |
| ICP-021 P0 Management 路由 | — | 对照管理 DID 建方法与有效路由 ID 表，迁移 common/management，区分 canister 与 subnet 目标 |
| ICP-022 P1 Cycles Ledger 与旧 Wallet | 019,021 | 按固定 Cycles Ledger DID 映射余额、转账和提取，保留旧 Wallet 适配与迁移说明 |

## [[0.7.0] 区块归档、NFT 与 Governance](https://github.com/tuminfei/ic_agent/issues/24)

| 任务 | 前置 | 实施与产物 |
|---|---|---|
| ICP-023 P1 ICRC-3 分页与归档 | — | 实现 ICRC-3 区块区间、归档回调和分页终止，限制重复回调 |
| ICP-024 P1 ICRC-7 和 ICRC-37 | — | 按 ICRC-7 与 ICRC-37 DID 映射所有权、批量转移、授权和撤销，保留逐项结果 |
| ICP-025 P1 NNS Governance 版本化接口 | — | 固定治理 DID 与来源版本，更新 common/governance 适配，记录已支持查询及未覆盖方法 |

## [[0.8.0] RBS、示例与性能基准](https://github.com/tuminfei/ic_agent/issues/25)

| 任务 | 前置 | 实施与产物 |
|---|---|---|
| ICP-026 P1 公共 API 类型检查 | — | 列出公共常量与方法，完善 sig 下 RBS 和 Steep 配置，覆盖关键字、可空值和异常文档 |
| ICP-027 P0 更新文档并运行示例 | 026 | 更新 README、YARD、安装和迁移示例，按离线与本地分类并接入 CI |
| ICP-028 P1 建立吞吐和分配基线 | — | 固定基准环境和输入集，测 Principal、Candid、请求 ID 和证书验证的吞吐与对象分配 |

## [[0.9.0] 跨 SDK 一致性与候选版验收](https://github.com/tuminfei/ic_agent/issues/26)

| 任务 | 前置 | 实施与产物 |
|---|---|---|
| ICP-029 P0 固定 Rust、JS 参考版本，双向验证 Candid、Principal、请求 ID 和认证状态 | — | 锁定 Rust 与 JS 参考实现、官方向量和样本摘要，双向验证编码、签名、请求 ID、证书及兼容差异 |

## [[1.0.0] 迁移、打包与发布决策](https://github.com/tuminfei/ic_agent/issues/27)

| 任务 | 前置 | 实施与产物 |
|---|---|---|
| ICP-030 P0 完成迁移指南、候选包安装、回退演练及发布检查表 | — | 完成迁移指南、变更记录和候选包，演练无发布凭据的构建及回退。汇总八阶段证据 |
