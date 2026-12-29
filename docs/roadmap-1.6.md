# ic_agent v1.6.0 更新提案

2026-12-29 UTC · [v1.5.0 基线 3917398](https://github.com/tuminfei/ic_agent/tree/3917398a651750a098922e40c13411ec02d05ed3) · [Epic #88](https://github.com/tuminfei/ic_agent/issues/88) 已关闭 · [ICP-065 / #86](https://github.com/tuminfei/ic_agent/issues/86) 继续开放。[Epic #95](https://github.com/tuminfei/ic_agent/issues/95) 已立项，按 #96、#86、#97、#98、#99、#100、#101、#102 顺序实施。

建议先让高层调用直接使用二进制参数，补齐经认证的子网发现，再将超时与取消能力带到生成的方法。给 #86 一轮限时实验，达不到原门槛就继续逐条读取，其他模块可独立交付。配套新增 10 个可运行示例，覆盖离线入门、PocketIC 实战与 AI 应用接入。

以下调研为立项时的基线。实施进展和剩余门槛见[本地验收记录](v1.6-evidence.md)。

## 上游变化与取舍

| 对照 | Ruby 基线与决策 |
| --- | --- |
| [Rust ic-agent 0.51.0](https://docs.rs/ic-agent/0.51.0/ic_agent/agent/struct.Agent.html) 提供已签名请求的发送与等待，[动态路由](https://docs.rs/ic-agent/0.51.0/ic_agent/agent/route_provider/struct.DynamicRouteProvider.html) 支持延迟选择 | [RouteProvider](../lib/ic_agent/route_provider.rb) 已有认证发现、轮询与冷却。先做可选延迟策略。离线签名信封的导入、校验、过期和恢复需独立设计，后移 |
| [Go v0.9.2 子网接口](https://github.com/aviate-labs/agent-go/blob/v0.9.2/subnet.go) 支持 GetSubnets 和 GetSubnetsInfo，[请求上下文](https://github.com/aviate-labs/agent-go/blob/v0.9.2/query.go) 可控制调用 | [SystemState](../lib/ic_agent/system_state.rb) 支持按 canister 定位和按 ID 查询，缺完整目录和类型。Agent 已支持查询取消和更新回执，高层调用缺统一入口。Go Protobuf 适配待有真实服务夹具再做。[alpha](https://github.com/aviate-labs/agent-go/releases/tag/v0.10.0-alpha) 单独跟踪 |
| [IC 规范 0.72.0](https://docs.internetcomputer.org/references/ic-interface-spec/changelog/) 与 [HTTPS 路由](https://docs.internetcomputer.org/references/ic-interface-spec/https-interface/) | 已有 200 个导入、1,100 个导出限制预检、历史 args_hash、v3 query/read_state 和 v4 call。继续回归。非根子网的 v3 范围读取遵循分片路径。子网目录不等于有权限调用 [list_canisters](https://docs.internetcomputer.org/references/management-canister/#list_canisters) |
| [认证状态树](https://docs.internetcomputer.org/references/ic-interface-spec/#subnet-information) 与 [管理接口](https://docs.internetcomputer.org/references/ic-interface-spec/management-canister/#ic-method-subnet_metrics) | 支持 application、verified_application、system、cloud_engine 四种类型。实验性 subnet_metrics 的 block_height 和 million_round_instructions_total 属于 canister 调用，不能当成 ingress 认证指标。阈值 secp256r1 也与本地身份签名分开 |
| [Rust ic-utils 管理接口](https://docs.rs/ic-utils/0.51.0/ic_utils/interfaces/management_canister/struct.ManagementCanister.html) 支持快照数据读写 | v1.5 已补分段读。导入元数据、上传分段、处理未决写入及显式恢复需要单独验收，建议下一阶段做。禁止隐式覆盖或恢复 |

本轮核对的稳定版本与 [v1.5 开发记录](v1.5-evidence.md) 相同。[网络看板 API](https://ic-api.internetcomputer.org/api/v3/subnets) 采样时有 41 个子网，27 个 application、11 个 verified_application、3 个 system，执行版本有两种。仅作为混合版本测试的背景，禁止硬编码数量、从看板补证明或把仓库 HEAD 当成全网部署状态。

## 两项实测如何影响排期

### #86 的限制在于可合并的时间窗口

[v1.5 候选实验](benchmarks/1.5.0-loopback.json) 在版本号更新前完成。以下两列 p95 均为关闭到开启，单位 ms。新一轮仅在正式标签测关闭状态，再按原时序模拟共享。

| 传输 | 旧实验并发 4 HTTP/条 | 旧实验并发 4 p95 | 旧实验串行 p95 | 新实测 HTTP/条 | 模拟可加入比例 | 模拟 HTTP/条 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| 默认 | 1.654 | 57.747 → 57.298 | 4.889 → 12.643 | 2.000 | 29.0% | 1.710 |
| 连接池 | 1.595 | 51.537 → 47.984 | 3.618 → 4.430 | 2.000 | 37.2% | 1.628 |

[去标识化样本与编码数据](benchmarks/1.5.0-overlap.json.gz) 使用 macOS arm64、CRuby 4.0.10、Bundler 4.1.4。PocketIC 16.0.0 回环，原生 BLS，池大小 16。临时副本在 [profile.rb](../test/pocketic/profile.rb) 中限定宽度 4，关闭共享，每种传输两个实例各 500 条 counter.get。2,000 条均通过结果检查与验签。用单调时钟记录每线程 read_state_raw 与 read_state_endpoint 的进出时间，排除预热。每批四条，文件中 waves 按批内最早起点归零，单位 ns，列顺序见 columns。

按起点排序，只有在前一个发起者结束前进入的请求才加入，加入者不延长窗口，批间清空。分别使用 endpoint 全程、raw 全程和 raw 入口至 endpoint 出口，三种回放都得到默认 710、池化 628 次独立读取。每千条要低至 500 次才满足 HTTP 门槛。仅提前到签名前没有改变这个样本的结果。真实调度会随合并变化，回放无法预测延迟或证明理论极限。旧实验串行绕过共享仍有波动，需配对复测。

### 高层参数编码有可复现的额外成本

[Canister](../lib/ic_agent/canister.rb) 和 [Interface](../lib/ic_agent/interfaces.rb) 先生成 hex，[请求构造](../lib/ic_agent/protocol/requests.rb) 再还原。禁网下对一个 Candid text 参数（1,048,576 个 ASCII x）先断言两路字节相同，再交替先后顺序，每组开始前执行 GC.start。12 组各 10 次的单次均值取中位数，单调时钟测得：

| 路径 | 中位耗时 |
| --- | ---: |
| 先 Candid.encode 再 pack H* | 9.714 ms |
| Candid.encode_bytes | 0.291 ms |

这里只测编码。上线判断还要看真实请求、解码和内存。另对快照读取参数做进程内签名类型复用试验，分配量下降但耗时未改善，暂缓类型缓存，避免共享可变对象。

## 实施顺序与验收

### 1. ICP-071 · P0 · 互操作和网络基线 · 1–2 人日

固定 Rust、Go 稳定版、Go alpha、JS 和管理 DID 的版本与哈希。保留 [Go Unicode record 差异](v1.4-evidence.md)，每个向量单独报告，避免首个差异遮住后续结果。对 PocketIC 16.0.0 和 [16.1.0](https://github.com/dfinity/pocketic/releases/tag/16.1.0) 分别校验包摘要，跑认证查询、分片范围、部署、快照回环。两版结果可比后再切默认。新增差异须定位并记录，缺失环境记阻塞。

### 2. ICP-065 · P0 · #86 限时验证 · 3–4 人日

先记录每批 query 返回到 read_state 开始的偏差。对照批内预计算分组键、复用有界工作线程两种调度方式，分别测排队和验签耗时。只共享同批、同目标、有效路由、根、身份、验证后端及配置一致且仍在途的不可变正文。禁止人为等待凑批、跨批缓存和共享验签结论。逐条验证时间、委托、请求 ID 与节点签名。

默认与池化分别用 1、4、8、16 并发，开关每档至少 1,000 条已验签查询，正反顺序配对。每种传输均需并发 4 平均 HTTP ≤ 1.5、p95 降低 ≥ 15%、串行 p95 回退 ≤ 5%，以未取整数据判定。覆盖混合目标、轮换、错误目标、缺证明、发起者超时、等待者取消与资源释放。独立认证复核通过才允许提供可选开关。超时或未达标则公布分项结果，保留 #86 开放，不阻塞其他交付。

### 3. ICP-072 · P0 · 高层二进制参数 · 4–6 人日

先给内置 Agent 增加保留类型解码的二进制通路，再接 Canister、Interface 和生成客户端。外部代理在调用前确定是否走旧 hex 适配器。不得在提交异常后切路径重试。保持返回结构、位置路由和错误类型。

空参数、Unicode、整数、record、blob 与 1 KiB / 64 KiB / 1 MiB text 对比请求字节和固定时钟下的请求 ID，丢包断言只提交一次。建议门槛为 1 MiB 参数准备中位耗时降低 ≥ 50%，小请求端到端 p95 回退 ≤ 5%。两种传输分别记录 CPU、分配、GC、独立进程峰值 RSS、吞吐和延迟。

### 4. ICP-073 · P0 · 认证子网目录与类型 · 4–6 人日

先在根子网验证能否取得完整的子网 ID 证明，再决定是否公开 SystemState.subnets。单次根读取列出 ID，详情按需获取，禁止默认逐个读取指标。单独提供类型读取，保留现有 subnet_info 返回结构。验证根、证书时间与目标，限制树深度、节点数和总字节数。

用多子网、旧证书缺字段、未知类型、剪枝、重复标签、错根、过期和分片范围夹具验证。区分已证明缺失与证明不全。未知类型不得赋予权限。若无法证明目录完整性，仅交付已验证的单目标类型查询，目录保持阻塞。纯 Ruby 与原生后端结果一致并经独立复核。

### 5. ICP-074 · P1 · 高层调用预算 · 3–4 人日

提供独立调用选项对象，避免抢占 DID record 的 timeout 等字段。将单调截止时间和取消信号贯穿排队、查询、读取与轮询。提交前取消零写入，提交后按原请求 ID 恢复。验证同名方法隔离、旧代理、连接池等待和超时释放。明确文档中无法中断的底层操作。

### 6. ICP-075 · P1 · 可选延迟路由 · 4–6 人日

保留默认轮询，仅依据已配置或认证发现的端点和被动采样的延迟移动平均值选路。限制采样状态，保留冷却、恢复探索及读重试预算。用快、慢、抖动、429、503 和断连的多端点回环夹具，验证路径、故障恢复和未知写入零重放。建议异构端点 p95 降低 ≥ 15%，同速回退 ≤ 5%，未达标不开放策略。

### 7. ICP-076 · P1 · IC AI 应用接入与互操作验证 · 2–3 人日

建议纳入应用层示例、固定接口夹具和回归测试。复用 ICP-072 的参数编码和 ICP-074 的超时语义，不增加推理引擎、模型依赖、自动工具执行器或全局 AI 客户端。

#### 选择调用边界

- 推荐 Ruby → 调用方指定的应用 canister → LLM canister。应用负责鉴权、模型选择、费用和工具授权。[官方指南](https://docs.internetcomputer.org/guides/backends/ai-inference/)中的 prompt 和 chat 是高层用法。[示例后端](https://github.com/caffeinelabs/llm/blob/e54792ba2cd550878076ae5963be4d27640417fe/examples/quickstart-agent-rust/src/backend/backend.did) 返回文本，若要让 Ruby 收到工具请求，后端需显式暴露结构化结果。
- [上游示例 DID](https://github.com/caffeinelabs/llm/blob/e54792ba2cd550878076ae5963be4d27640417fe/examples/quickstart-agent-motoko/deps/candid/w36hm-eqaaa-aaaal-qr76a-cai.did) 中 v0_chat 返回文本，v1_chat 返回可选内容和工具请求，均为 update。示例 DID 的 SHA-256 为 0c751507e79d9b54c8ccf8fffc2da6d473af7ae6e78dd548d74951daaa0acd70。它只用于兼容性验证，未确认主网部署的接口版本或外部 ingress 的直接调用权限。
- [Rust 库](https://github.com/caffeinelabs/llm/blob/e54792ba2cd550878076ae5963be4d27640417fe/rust/README.md)列出 Llama、Qwen、Gemma 等模型，每次附带 1000 亿 cycles，未使用部分退回。[Motoko 库](https://github.com/caffeinelabs/llm/blob/e54792ba2cd550878076ae5963be4d27640417fe/motoko/README.md)还描述预存余额与 Cloud Engine 的跨子网限制。Ruby 外部请求无法按跨 canister 调用方式附带 cycles。模型、价格、限额与付款方式由应用配置，不硬编码免费承诺。
- [ICP MCP 服务发现](https://docs.internetcomputer.org/guides/frontends/service-discoverability/)涉及站点声明和用户授权。单独评估，只做文档指引，不自动发布站点清单或将 DID 方法注册成可执行工具。

#### 证据与验收

本次在 3917398、CRuby 4.0.10、禁网环境中以 Canister 和临时替身模拟 update_raw。上述 DID 的 v0 文本、v1 工具请求和回传结果三组 Ruby 自编解码通过。parameters 为 opt vec parameter，传单层记录数组失败，按双层数组表示存在的向量后通过。这是输入形状差异。尚未做跨语言比对、实际模型推理或付费调用。

1. 在英文指南提供能离线运行的应用后端示例。明确接口归属、会话历史归属、费用边界与非流式响应。使用本地模拟 canister 验证完整更新和回执流程，CI 无需模型、主网、余额或第三方密钥。
2. 固定独立 Rust 或 JS 向量，校验 Unicode、多轮消息、缺省与空向量、带参数工具、无文本响应和工具 ID 回传。对照旧 hex 与新二进制路径。工具仅作为数据返回，未知工具不得触发调用。
3. 覆盖拒绝、超时与响应丢失。提交后保留原请求 ID，断言只提交一次。日志和异常不得含提示词、工具参数、模型输出或凭据。真实服务验证与模拟结果分开记录。直接主网适配待取得明确的 ingress、费用和接口证据再决定。

### 8. ICP-077 · P1 · 可运行的英文示例集 · 3–5 人日

保留 [examples/offline.rb](../examples/offline.rb) 及其原有运行命令。将[英文指南](sdk-guide.md)中需要拼接上下文的片段整理为可独立运行的脚本。新增 10 个案例，连同原入口共 11 个。ICP-077 负责其中 8 个及公共运行工具，另 2 个由 ICP-076 实现，统一收录和验收。

| 建议路径（相对 examples/） | 用户要完成的任务 | 可核对的结果 |
| --- | --- | --- |
| offline/candid.rb | 编解码 Unicode、record、variant、opt 与 blob | 字节往返一致，超限输入明确失败 |
| offline/identity.rb | 创建临时身份并派生 Principal 和子账户 | 只显示公开标识，校验 32 字节子账户 |
| offline/actors.rb | 从两个显式 DID 创建含同名方法的 Actor | 用本地替身检查两套签名互不干扰，错误 DID 不触发联网 |
| offline/ledger.rb | 组装 ICRC-1 余额与 ICRC-2 授权额度查询 | 用固定响应演示整数金额和可选字段，不发送交易 |
| offline/deployment.rb | 规划 Wasm 分块并从已确认哈希计算待上传块 | 含重复块的夹具只列出缺块，零写入 |
| pocketic/counter.rb | 查询计数器、提交一次更新、凭回执恢复 | 状态只增加一次，重复等待不重新提交 |
| pocketic/batch.rb | 有界批量查询、取消和处理部分失败 | 结果与输入索引对应，取消后释放资源，不依赖 #86 |
| pocketic/subnet.rb | 定位 canister 所属子网并读取认证信息 | 核对目标与证明，缺字段明确报告，不依赖全网枚举 |
| ai/chat.rb | 通过模拟应用后端完成中文多轮对话 | 明确标记模拟结果，核对历史消息顺序 |
| ai/tools.rb | 解析工具请求并回传固定结果 | 关联原工具 ID，未知工具不执行 |

#### 文档和验收

1. 新增英文 examples/README.md，从项目 README 和 SDK 指南双向链接。按任务列出先决条件、完整命令、输入、预期输出、常见错误和是否写入。提供从离线入门到本机调用再到 AI 的学习顺序。
2. 每个脚本都可从新进程启动。离线组禁网执行，PocketIC 与 AI 组复用[回环测试工具](../test/pocketic/README.md)，提供一条命令自动准备并销毁独立实例。拒绝非回环地址，不依赖主网、真实密钥、付费服务或模型下载。
3. 在 CI 中分别执行离线和集成组，逐例断言输出与副作用，失败返回非零。按 [ICP-027](../ACCEPTANCE.md) 在仓库外用新安装的 Gem 重跑示例，确保无需加载仓库 lib。检查文档命令、链接及示例清单，区分模拟响应与真实回环验签。保留原入口作为兼容性回归。

## 发布边界

P0 预计 12–18 人日，含 AI 接入和示例集等 P1 共 24–36 人日，另计独立复核与外部等待。保留 Ruby 3.4、4.0、4.1 和可选原生后端。按[验收方案](../ACCEPTANCE.md)验证离线双种子 17/91、跨平台 CI、独立安装、RBS、包清单、PocketIC 与签名认证独立复核。同步 README、[英文指南](sdk-guide.md)、迁移说明和变更记录。回退时恢复旧编码与轮询，停用共享并保留未决请求 ID。以上为实施后的验收要求，本次未运行发布矩阵。
