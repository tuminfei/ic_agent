# ic_agent v1.3.0 更新提案

2026-12-28 · 基线 [v1.2.0](https://github.com/tuminfei/ic_agent/releases/tag/v1.2.0)（549e726）。[前期方案](sdk-parity.md) 的第一阶段已在 [#65](https://github.com/tuminfei/ic_agent/issues/65) 完成。本页给出建议范围和目标，[Epic #72](https://github.com/tuminfei/ic_agent/issues/72) 按 #73 至 #77 实施。

**建议先交付认证查询提速和运维读取，再交付开发工具与身份扩展。** 验收场景是 Ruby 服务从本地 DID 生成客户端，执行有界、逐条验签的批量查询，在有权限时读取指标和日志，定位最近部署时间。延续默认单网关、固定根、旧 hex、位置参数、字符串键和 SyetemState。

实施结果见[本地验收记录](v1.3-evidence.md)，以下保留规划时的基线与目标。

## 实测基线与决策

macOS 27.2.1 arm64，CRuby 4.0.10，Bundler 4.1.4，冻结依赖。先 bundle check，在 macOS sandbox-exec 拒绝网络下执行 ruby test/offline_test.rb（5/5）和 bundle exec ruby test/release_benchmark.rb。[原始 JSONL](benchmarks/1.2.0-macos-arm64.jsonl) 每组 median 与 samples 依次为 CPU 微秒、墙钟微秒、分配对象数，均按单次操作计算。下表取预热后五轮中位数。

| 场景 | 墙钟 | 分配对象 | 对下一步的影响 |
| --- | ---: | ---: | --- |
| 固定时钟、单份合成证书验证 | 92.68 ms | 730,312 | CPU 87.96 ms，先拆解证书验证和对象分配 |
| 1 MiB 文本二进制编解码往返 | 0.618 ms | 102 | 增补 blob、嵌套 record 和峰值内存，暂缓重写编码器 |
| 小 DID 构造 Actor | 35.37 µs | 207 | 静态绑定主要改善类型检查与接口漂移检测 |
| 模拟 16 次串行查询 | 354.68 ms | 4,442 | 每次模拟等待 20 ms |
| 同一模拟负载，并发 4 | 95.20 ms | 4,796 | 约 3.73 倍，仅说明等待可重叠 |

模拟组未启用查询验签，不推算主网吞吐。证书样本未覆盖完整委托链，不能直接换算一次查询的延迟。[Agent](../lib/ic_agent/agent.rb) 默认在每个查询之后读取 subnet，由 [Certification](../lib/ic_agent/certification.rb) 校验证书及各自响应。应分别测 HTTP 往返、证书验证、节点签名与解码。沿用[已有并发实验](agent-epic.md)，暂不提高默认并发。

## 协议和运行时

- 对照 [IC 规范更新记录](https://docs.internetcomputer.org/references/ic-interface-spec/changelog/) 0.72.0（2026-11-30），本次 changelog.md SHA-256 为 9f07be3ce0d155e146f88e6a2f64378efbc77254092d779fd27ce001a738ed5b。按 [HTTPS 接口](https://docs.internetcomputer.org/references/ic-interface-spec/https-interface/) 保留 status v2、query 和 read_state v3、call v4。版本号描述不同操作，不据此推断最低节点版本。0.72 的 Wasm 导入导出限制归入后续安装预检。
- [管理接口](https://docs.internetcomputer.org/references/ic-interface-spec/management-canister/) 按外部用户可调用方式逐项核验。[内置描述](../lib/ic_agent/interfaces/ic.json) 已含日志、指标、args_hash 等字段，但 [Management](../lib/ic_agent/standards.rb) 有独立方法白名单。canister_info 已可用，补查询回归。0.69 的实验性管理方法 subnet_metrics 与已有认证树读取分开。保留整数，说明 consumed_cycles_total 可能下降，不能用作单调计数器。
- 互操作固定 [Rust ic-agent 0.51.0](https://docs.rs/ic-agent/0.51.0/ic_agent/)、[Go v0.10.0-alpha](https://github.com/aviate-labs/agent-go/releases/tag/v0.10.0-alpha) cbc210ab 和既有 JS 样本。Go [稳定版 v0.9.2](https://github.com/aviate-labs/agent-go/releases/tag/v0.9.2) 单列差异。用 [ICP CLI 1.11.0](https://github.com/dfinity/icp-cli/releases/tag/v1.11.0) 做本地接入冒烟，记录实际支持的接口。更新上游台账里的 Go 计划状态。
- 按 [Ruby 维护分支](https://www.ruby-lang.org/en/downloads/branches/) 保留 CRuby >= 3.4，3.4、4.0、4.1 在 Linux x86_64、Linux arm64、macOS arm64 做九组必过测试。开发固定 4.1.0，CI 补 4.1 最新补丁浮动测试。保留 3.3 拒装，Windows、musl、JRuby 待原生依赖及安装验证后再承诺。先把 README、英文指南和 CHANGELOG 中的候选版措辞与安装命令同步至 1.2.0。

## 建议拆分与验收

| 顺序 | 工作量 | 模块与验收 |
| --- | --- | --- |
| A · P0 | 3–4 人日 | 基准与可观测性。提供可选事件回调，记录排队、网络、证书、解码耗时和 HTTP 次数，不记录请求载荷、身份或签名。默认传输和持久池分别测 1/4/8/16 并发，记录吞吐、p50/p95/p99、CPU、RSS、GC 和线程。逐项验证失败、取消、连接归还。 |
| B · P0 | 5–8 人日 | 依赖 A。先定位证书验证分配热点，比较现有实现与维护中的可选原生后端。以相同样本 CPU 降低 30%、分配减少 40% 为目标。若收益不足，单独评估仅同一批次合并同时在途的相同子网读取。隔离根、身份与委托、有效目标、路由和时效，逐条绑定请求 ID 验签。等待者独立取消，覆盖轮换、过期、错误根、缺证明。未经独立复核保持原路径，不做跨批缓存。 |
| C · P0 | 4–6 人日 | 认证状态与管理读取。补 canister_creation_timestamp、last_install_timestamp，保留纳秒整数，区分已证明缺失和证明不全。开放 canister_metrics、fetch_canister_logs 查询，验证按索引或时间过滤、截断续读、去重、权限拒绝。回归 canister_info 的新旧 args_hash、status_visibility 与 log_memory_limit。外部日志读取禁止转更新。 |
| D · P1 | 5–7 人日 | 本地 DID 生成 Ruby 客户端和 RBS，复用 AST。提供 --check 漂移检测，重复生成字节一致，同名异签名服务、递归类型、保留名与路径均有样本。生成客户端与动态 Actor 的方法、参数字节、有效路由一致。Steep 正反例和新 gem 安装通过。 |
| E · P1 | 4–6 人日 | P-256 用户身份与外部签名器。采用维护中的库，对一次性身份做 Ruby/Rust/Go 的公钥、sender、请求 ID 与签名互验，覆盖委托及错误输入。独立复核后启用。IC 0.70 的阈值 ECDSA 属于 canister 侧能力，不能据此推断用户身份或特定网络密钥可用。 |

合计 21–31 人日，含聚焦测试和文档，不含平台排队和独立评审。C 可与 A/B 并行。B 的可选方案若需要额外原生平台移植或更改信任边界，拆出单独评审，不阻塞其他模块。D/E 可独立延期。

## 发布门槛与后续

1. 同机同 Ruby 对照 549e726 和候选提交，预热后至少五轮。PocketIC 每档累计至少 1,000 条已验证查询，纳入排队时间。以并发 4 的 p95 降低 20% 为目标，串行 p95 回退超过 5% 时复测归因。目标尚未实测。模拟、回环及平台证据分别记录。
2. 遵循[验收方案](../ACCEPTANCE.md)，断网保护先行，双种子 17/91 用例集相同且非空，零失败、跳过、出站。通过兼容、互操作、RBS、安装、九组 CI 和独立签名认证评审。回环写入丢响应只提交一次，原 ID 恢复。回退时停接请求，按原身份、目标与 ID 对账，关闭连接池，恢复 1.2.0 与锁文件。
3. v1.4 优先分块上传与安装、快照恢复和模块哈希验证，按操作区分目标与存储 canister。未知写入不自动重装，不清理共享分块。HTTP 资产响应认证与有界流、Internet Identity、HSM 按业务需求单独立项。暂缓通用 Future/Fiber。
