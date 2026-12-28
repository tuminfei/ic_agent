# Ruby 1.1.0 之后的 Rust / Go SDK 对齐提案

[1.2.0 候选版实施与验证记录](v1.2-evidence.md) · 以下差距表保留 1.1.0 基线。

建议先让应用能从认证状态读取 DID，并在多个网关之间安全切换。用同一批离线样本检验三种语言收到的字节、身份和请求 ID。静态绑定和新签名算法单独交付，避免阻塞基础能力。

## 对照范围

- Ruby [9dbcb63](https://github.com/tuminfei/ic_agent/commit/9dbcb635e97c31a8b9d01eb24e9eabf305cf17dc) 与 v1.1.0 仅 Docker 发布工作流不同。依据公开入口及其调用链。历史 [ICP-029](https://github.com/tuminfei/ic_agent/issues/26) 和 [ICP-050](https://github.com/tuminfei/ic_agent/issues/62) 的结论限于各自版本、样本和环境。
- Rust [agent-rs 0.51.0][rs] 包括 ic-agent 核心和 ic-utils 等配套 crate。Go [Aviate Labs agent-go v0.10.0-alpha][go] 沿用 [ADR-0002](decisions/0002-agent-concurrency.md) 的实现，固定提交而非浮动分支。Go 预发布接口仅做对照。协议冲突按 [IC 接口规范](https://docs.internetcomputer.org/references/ic-interface-spec/) 核实。
- 本次为源码盘点。下表的缺口指公开 SDK 能力，应用自行拼装低层请求不计作专用接口。版本和工作量为建议，未创建新议题或变更历史验收。

## 模块差距

| 能力 | Rust | Go | Ruby 1.1.0 与补齐方向 |
|---|---|---|---|
| 请求生命周期 | [Agent][ra] 支持签名、提交、等待和已签名请求检查 | [Call][gc] 和 [Query][gq] 支持 Context | [Agent](../lib/ic_agent/agent.rb) 已有 submit_update、resume_update、query_many 和 [可取消等待](../lib/ic_agent/update_receipt.rb)。缺单次查询到 HTTP 的统一取消与期限，离线签名检查也未统一封装 |
| 原始消息 | [Agent][ra] 的调用构造器收发字节 | [QueryRaw / QueryProto][gq] 和 [CallRaw / CallProto][gc] | [回复处理](../lib/ic_agent/protocol/responses.rb) 对 DIDL 前缀自动解码。补显式 bytes 模式，Protobuf 交给应用 |
| 认证状态 | [Agent][ra] 读 metadata、subnet metrics 和 API 边界节点 | [GetCanisterMetadata][ga]、[GetSubnetMetrics][gs]、[GetAPIBoundaryNodes][gr] | [SyetemState](../lib/ic_agent/system_state.rb) 已有时间、控制器、模块哈希、子网公钥与范围。[Canister](../lib/ic_agent/canister.rb) 接受 metadata 回调和版本缓存。缺内置认证读取及上述三个专用入口 |
| 网关选择 | [轮询][rr]、[动态路由][rd] | [静态、随机、轮询及节点发现][gr] | [Route](../lib/ic_agent/route.rb) 已处理有效目标和端点，[Client](../lib/ic_agent/client.rb) 使用一个基础 URL 或注入传输。缺内置主机选择、健康状态和发现 |
| 身份 | [P-256][rp]、独立 [HSM][rh] | [P-256][gp]、[II 委托验证][gi] | 已有匿名、Ed25519、secp256k1、委托和 [ExternalIdentity](../lib/ic_agent/signing.rb)。缺 P-256。外部签名回调、PKCS#11 设备适配和 Internet Identity 的 canister 签名验证分别验收 |
| DID 开发工具 | [ic-utils-bindgen][rb] | [goic generate][gb] | 已有 [AST](../lib/ic_agent/ast)、运行时 Actor 和 SDK 自身 RBS。缺从业务 DID 生成 Ruby 客户端、RBS 和检查接口漂移的 CLI |
| 管理与系统服务 | [ic-utils][rm] 提供分块安装、快照、日志等接口 | 以通用调用和生成器为对照 | [Standards::Management](../lib/ic_agent/standards.rb) 允许 8 个 canister 方法及 3 个 subnet 方法。缺上述运维封装。已有 Ledger、Cycles、ICRC-1/2/3/7/37 和部分治理查询，逐方法盘点，不能从 DID 文件推断全覆盖 |
| HTTP 资产 | [ic-utils HTTP][rt] 提供请求及流式回调类型 | [certification/http][gt] 有证书头、表达式和响应校验 | [Certification](../lib/ic_agent/certification.rb) 已验 IC 证书和查询签名。缺 HTTP 响应内容、头及路径认证和有界流式读取，普通查询验签无法替代 |
| 一致性 | Rust 已接入回放 | Go 尚未接入 | [现有 X1–X3](../test/interop/README.md) 用 Rust 和 JS。保留 JS，增加 Go 驱动和差异清单 |

## 第一阶段 · 建议 1.2，约 14–22 人日

[Epic #65](https://github.com/tuminfei/ic_agent/issues/65) 按 [ICP-051](https://github.com/tuminfei/ic_agent/issues/66)、[052](https://github.com/tuminfei/ic_agent/issues/67)、[053](https://github.com/tuminfei/ic_agent/issues/68)、[054](https://github.com/tuminfei/ic_agent/issues/69) 顺序实施。估算含开发和聚焦测试，独立评审与平台排队另计。

| 顺序 | 模块与边界 | 交付和验收 |
|---|---|---|
| 1 · P0 · 3–5 日 | test/interop/go 与共享样本，扩展 ICP-029 | 锁 Go 工具链、模块和校验和。先复用 Principal、请求 ID、UTF-8、两种签名，再加 blob、opt、variant、超大 nat、非 ASCII 字段和空结果。双向解码比语义，确定性编码比字节，签名互验。证书有效、过期及篡改分开计数。未支持项逐例列出，禁止静默跳过 |
| 2 · P0 · 4–6 日 | system_state.rb、certificate.rb、canister.rb | 新增认证 metadata、subnet metrics、边界节点读取。先提供可选 metadata 回调实现，显式 DID 优先，非法显式输入零联网。固定根、时间、有效目标、正常和裁剪树。沿用 lookup_result 的 found、absent、unknown，只有已证明不存在才能按配置继续查找。错误根、旧证书、缺证明均停止 |
| 3 · P0 · 4–6 日 | client.rb、独立 RouteProvider、persistent_transport.rb | 先支持显式 HTTPS 主机列表和轮询，默认单 URL。认证发现独立开关，依赖第 2 项。连接池按主机隔离。两台模拟网关覆盖 429、503、断连、恢复和总期限。只读按预算切换，写入响应丢失时总提交数为 1，按原 ID 和有效目标恢复。发现失败保留显式配置，不改变根 |
| 4 · P1 · 3–5 日 | agent.rb、protocol、query_batch.rb、update_receipt.rb | 另加 query_bytes 和 update_bytes，输入输出为二进制 String，覆盖空串、高位字节、DIDL 前缀、同步和轮询回复。旧 raw 调用形状不变。查询的剩余预算传入排队、HTTP、退避和验签，分别验证发送前取消、阻塞读取和等待者隔离，明确中断能力 |

**完成场景**　给定 canister ID 和可信根，应用能显式选择通过认证元数据构造 Actor。网关 A 读失败后可由 B 完成认证读取。更新响应丢失后复用请求 ID，回环计数器只增长一次。模拟切换与真实 PocketIC 证据分别记录。

## 第二阶段 · 建议 1.3

1. **P-256 身份**。先冻结 DER 公钥、sender、签名格式和外部 signer 契约。使用维护中的库，Rust、Go 与 Ruby 互验一次性身份，覆盖错曲线、错误公钥和委托。独立评审通过后开放。HSM 和 II 分开立项。
2. **DID 到 Ruby / RBS**。复用 AST，不增加解析器。只读取本地 DID，生成实例级客户端与类型，支持 CI 检查差异。双服务同名异签名、Ruby 保留名、递归及引用类型必须通过。重复生成逐字节相同，生成与动态 Actor 请求一致。
3. **管理运维**。先补日志和分块上传、列举、安装、清理，再做快照。按固定管理 DID 列出方法、参数和有效路由。PocketIC 验证模块哈希和恢复前后状态，区分权限不足与环境不支持。未知结果不自动重装或清理共享分块。

## 后续选择与共同门槛

- 有资产网关需求时单独做 HTTP 认证。固定协议版本、头、路径、响应体及流式上限，任何不匹配均不得返回已验证内容。离线签名封装、Bitcoin 专用接口和治理扩展按真实调用需求排序。继续沿用 [并发决策](agent-epic.md)，暂缓通用 Future/Fiber 和跨请求认证缓存。
- 夹具附来源提交、生成步骤、摘要与固定时钟。合成数据单独标记。禁止用 Ruby 实测结果覆盖期望值。每项同步 RBS、迁移说明和示例，保留位置参数、hex、字符串键和 SyetemState 拼写。
- 按 [验收方案](../ACCEPTANCE.md) 先验离线保护，再断网运行聚焦组和双种子 verify，核对非空相同 ID 集、零失败、零跳过、零出站。互操作、类型、安装和九组平台记录分列。集成仅用临时回环 PocketIC。签名、认证和资产须独立复核。
- 回退时停接新请求，按原身份、有效目标和 ID 核对未决写入，关闭新增连接池，恢复单网关、原调用入口和匹配锁文件。保留离线隔离及验签策略。

[rs]: https://github.com/dfinity/agent-rs/tree/775186dc572d874418ce87e5e9890e706bc5b836
[ra]: https://github.com/dfinity/agent-rs/blob/775186dc572d874418ce87e5e9890e706bc5b836/ic-agent/src/agent/mod.rs
[rr]: https://github.com/dfinity/agent-rs/blob/775186dc572d874418ce87e5e9890e706bc5b836/ic-agent/src/agent/route_provider.rs
[rd]: https://github.com/dfinity/agent-rs/tree/775186dc572d874418ce87e5e9890e706bc5b836/ic-agent/src/agent/route_provider/dynamic_routing
[rp]: https://github.com/dfinity/agent-rs/blob/775186dc572d874418ce87e5e9890e706bc5b836/ic-agent/src/identity/prime256v1.rs
[rh]: https://github.com/dfinity/agent-rs/tree/775186dc572d874418ce87e5e9890e706bc5b836/ic-identity-hsm
[rb]: https://github.com/dfinity/agent-rs/blob/775186dc572d874418ce87e5e9890e706bc5b836/ic-utils-bindgen/src/lib.rs
[rm]: https://github.com/dfinity/agent-rs/blob/775186dc572d874418ce87e5e9890e706bc5b836/ic-utils/src/interfaces/management_canister.rs
[rt]: https://github.com/dfinity/agent-rs/blob/775186dc572d874418ce87e5e9890e706bc5b836/ic-utils/src/interfaces/http_request.rs
[go]: https://github.com/aviate-labs/agent-go/tree/cbc210abfc24766ef7854632a61d87f1f4e87cfe
[ga]: https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/agent.go
[gc]: https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/call.go
[gq]: https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/query.go
[gs]: https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/subnet.go
[gr]: https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/api_boundary_nodes.go
[gp]: https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/identity/prime256v1.go
[gi]: https://github.com/aviate-labs/agent-go/tree/cbc210abfc24766ef7854632a61d87f1f4e87cfe/certification/ii
[gb]: https://github.com/aviate-labs/agent-go/tree/cbc210abfc24766ef7854632a61d87f1f4e87cfe/cmd/goic
[gt]: https://github.com/aviate-labs/agent-go/tree/cbc210abfc24766ef7854632a61d87f1f4e87cfe/certification/http
