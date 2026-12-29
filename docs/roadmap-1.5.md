# ic_agent v1.5.0 更新提案

2026-12-29 UTC · 基线 [v1.4.1](https://github.com/tuminfei/ic_agent/tree/94d22bb32bc81e95c9fd6cfae130503cbb4bda34) · [Epic #88](https://github.com/tuminfei/ic_agent/issues/88) · [实施证据](v1.5-evidence.md)。沿用 [ICP-065 / #86](https://github.com/tuminfei/ic_agent/issues/86)，实施顺序为 #89、#86、#90、#91、#92、#93。

建议用一个小版本交付三件事。让调用方能从 canister 查到经认证的子网，让大块上传减少一次十六进制往返，并给 #86 一次有退出条件的优化周期。若去重仍未达标，保留逐条验签，独立发布其余已验收功能。

## 上游与 Ruby 的差距

| 参照 | v1.4.1 现状 | 下一步 |
| --- | --- | --- |
| [Rust ic-agent 0.51.0](https://docs.rs/ic-agent/0.51.0/ic_agent/agent/struct.Agent.html) 有按 canister 和 subnet ID 获取子网信息的接口。[Go v0.9.2](https://github.com/aviate-labs/agent-go/blob/v0.9.2/subnet.go) 已能枚举子网和信息 | [SystemState](../lib/ic_agent/system_state.rb) 已有公钥、新旧范围、指标和边界节点。按范围查询需调用方已知子网 | 优先补单目标定位和按 ID 查询。全网枚举单独验证完整性与成本，禁止用不完整证明推断全网列表 |
| [Go 稳定版的请求上下文](https://github.com/aviate-labs/agent-go/blob/v0.9.2/query.go) 和 [v0.10.0-alpha](https://github.com/aviate-labs/agent-go/releases/tag/v0.10.0-alpha) 分开跟踪 | [Agent](../lib/ic_agent/agent.rb) 已有单次和批量查询取消、更新回执与恢复。[管理调用](../lib/ic_agent/management_writes.rb) 未统一暴露整个操作的预算 | 补部署级截止时间和取消，覆盖预检、提交与轮询。保留现有参数和错误类型 |
| [Rust ic-utils 0.51.0](https://docs.rs/ic-utils/0.51.0/ic_utils/interfaces/management_canister/struct.ManagementCanister.html) 和 [IC 管理接口](https://docs.internetcomputer.org/references/management-canister/#read_canister_snapshot_data) 支持快照内容读写 | Ruby 已有创建、列出、删除、恢复。[内置接口描述](../lib/ic_agent/interfaces/ic.json) 有元数据和数据读写方法，Management 缺对应封装 | 先补元数据和有界分段读取，导入、覆盖与自动恢复留到后续 |
| [IC 接口变更记录 0.72.0](https://docs.internetcomputer.org/references/ic-interface-spec/changelog/) 和 [HTTPS 接口](https://docs.internetcomputer.org/references/ic-interface-spec/https-interface/) | 已覆盖导入 200、导出 1,100 的预检和历史可选 args_hash，已有分片范围读取 | 固定新旧记录、分片边界和子网路由向量。区分 canister 与 subnet 的 read_state，指标走 subnet 路径 |

核查日从 [IC Dashboard 子网 API](https://ic-api.internetcomputer.org/api/v3/subnets) 按各子网执行时间取最近的副本版本，41 个子网中 40 个为 `9d7a33f0`，1 个为 `7a4b2153`。这是公开索引的时点观测，不能证明具体方法在每个子网都已启用。SDK 不依赖该索引建立信任。发版前重新核对规范、管理 DID 和 PocketIC，遇到不支持的方法返回明确错误，不自动改走旧接口重发更新。

## #86 复测结果

使用[现有工具](../test/pocketic/README.md)和[实验实现](../test/pocketic/inflight.rb)。同一机器、macOS 27.2.1 arm64、CRuby 4.0.10、Bundler 4.1.4、Node 24.13.0、PocketIC 16.0.0、原生 BLS。使用冻结的 native/Gemfile，锁文件 SHA-256 为 `94ccf890b7ae7e0954f648a29c8f4d5761742511f97f91296c98f1c50e84d4d9`。该 Ruby 与 .ruby-version 的 4.1.0 不同。

按默认关、默认开、池开、池关执行。设置 IC_AGENT_CONCURRENCY=1、IC_SAMPLES=500，切换 IC_PROFILE 和 IC_INFLIGHT。每组两个独立本机实例，并发 1、4、8、16 各 2 × 500 条，同目标共 16,000 条已验签查询，四次集成都成功，未记录失败。每波从启动至各查询返回计时，含排队和线程创建。合并两轮排序后取第 950 个样本，用原始秒数判定。

| 传输 | 并发 4 HTTP/条，关 → 开 | 并发 4 p95 ms，关 → 开 | 串行 p95 ms，关 → 开 | #86 |
| --- | --- | --- | --- | --- |
| 默认 | 2 → 1.719 | 58.350 → 53.831，降低 7.74% | 6.175 → 7.128，回退 15.43% | 三项未过 |
| 连接池 16 | 2 → 1.589 | 54.382 → 45.634，降低 16.09% | 9.522 → 4.219，降低 55.69% | HTTP 未过 |

[汇总](benchmarks/1.4.1-loopback.json)含吞吐、p50/p95/p99、CPU、分配、GC 和 RSS 采样值。[原始样本](benchmarks/1.4.1-loopback.jsonl.gz)仅保留工具输出的 JSON 行，各轮耗时已排序。连接池串行基线波动大，且串行无共享收益。下轮应交换实验顺序并重复，不能把本次差值作为主网加速承诺。

每条查询本身占一次 HTTP，因此并发 4 每千条最多允许 500 次额外请求。默认和池分别还有 719 和 589 次，需再减少 219 和 89 次。更高并发的结果不能替代并发 4 的门槛。

## 建议执行顺序

### 1. ICP-066 · P0 · 固定互操作证据，1–2 人日

记录 Rust、Go 稳定版与预发布版、规范、管理 DID 摘要和运行时。复用现有 Candid 预算、Unicode 字段、分块部署、同秒续传和历史参数夹具。固定时间与身份，核对请求字节、路由和结果，区分既有差异与新回归。发布前重跑，差异逐项说明。

### 2. ICP-065 · P0 · #86 限时优化，4–6 人日

- 先在测试工具分段计时，拆开排队、锁等待、网络、证书编解码和逐条验签。串行和无共享机会的批次直接走原路径。当前实验先解码，再编码并再次解码。尝试只共享传输返回的不可变证书字节，避免重新编码。
- 仅合并同一批内有效目标、路由、客户端、身份、根、验证后端和配置一致的重叠读取。逐条检查证书时效、委托范围、请求 ID 与节点签名。禁止跨批缓存或人为延迟请求来凑并发。
- 两种传输分别满足并发 4 平均 HTTP ≤1.5、p95 降低 ≥15%、串行 p95 回退 ≤5%。保持上述样本规模，每种顺序独立报告。补混合目标、首请求超时、等待者取消、轮换、错误目标、证明缺失、跨批隔离与线程释放测试。
- 只有性能、正确性、独立认证复核和跨平台 CI 全过才考虑默认关闭的可选入口。否则只交付测量和结论，#86 保持开放。

### 3. ICP-067 · P0 · 大块上传二进制直传，3–4 人日

[管理写入](../lib/ic_agent/management_writes.rb) 已经使用 blob 类型，但 Candid.encode 产生十六进制，[请求组装](../lib/ic_agent/protocol/requests.rb) 再 pack 回字节。禁网微测使用单字段 record，data 为 1 MiB 的 0x7b 二进制串。交替执行 `[Candid.encode(args)].pack('H*')` 和 `Candid.encode_bytes(args)`，各预热一次，逐次先 GC，11 轮单调时钟中位数分别为 **6.677 ms 和 0.186 ms**。逐次断言输出相同。这只测参数构造，未包含签名、网络和副本。

在内部提交路径分离二进制输入与类型化返回，先用于 upload_chunk 和安装参数。保留十六进制 API、回执类型、有效路由和 stored_chunks 的 nonce 行为。固定输入、时间和 nonce 后，要求报文字节和请求 ID 一致。复测 64 KiB 与 1 MiB，目标为 1 MiB 参数构造中位耗时降低至少 50%，完整上传 p95 回退不超过 5%，记录峰值 RSS。用 #82 同秒中断恢复、重复块、丢失响应验证提交次数，禁止跳过文件完整性检查。

### 4. ICP-068 · P0 · 认证子网定位，4–6 人日

建议在 SystemState 增加 subnet_for_canister 与 subnet_info。先返回经验证的子网 ID、公钥、证明时间及已证明的范围，明确范围是否完整。无需全网扫描，无默认持久缓存。对无委托的根子网单独验证，证据不足时明确返回无法确定。

用固定证书覆盖根与应用子网、旧路径与分片路径、区间首尾、迁移、过期、错误根和裁剪证明。证明缺失与已证明不存在分开处理。用 Rust 和 Go 结果核对同一组 ID，并在本机多子网环境验证实际路由。要求独立认证复核。

### 5. ICP-069 · P1 · 部署截止时间与取消，3–4 人日

传递一次单调截止时间，每步只使用剩余预算。测试预检取消、上传中断、提交后响应丢失和轮询超时。提交前取消为零次写入，提交后保留原请求 ID、目标和进度，恢复时先查状态，未知结果不得自动重发。覆盖默认传输与连接池，确保等待者和连接释放。

### 6. ICP-070 · P1 · 快照分段读取，3–5 人日

提供 read_canister_snapshot_metadata 和 read_canister_snapshot_data 封装，按 DID 的调用模式和权限执行。即便业务上只读，也保留管理更新的回执语义。支持按偏移读取到调用方提供的 IO，限制单段和总字节数。覆盖越界、短读、权限拒绝、快照删除与替换。对已知内容按段重组比对，禁止记录快照正文。若本机副本无法验证，标为阻塞并移出本次发布。

## 发布边界

P0 预计 12–18 人日，含两个 P1 共 18–27 人日，不含外部复核等待。先交付 P0。延迟感知路由、全网枚举、快照导入和离线签名信封工作流后排。路由策略要先用多端点故障与延迟夹具验证，单机同端点数据不足以支持修改默认策略。

沿用现有 Ruby 支持范围和可选原生后端。按[验收方案](../ACCEPTANCE.md)跑离线双种子 17/91、跨平台 CI、纯 Ruby 与原生后端、独立签名与认证复核、本机 PocketIC 和独立安装检查。同步 RBS、README、[英文指南](sdk-guide.md)和迁移说明。回退时关闭共享、恢复原编码适配器，保留未决请求 ID。本文只记录基线和提案，以上发布检查待实施后执行。
