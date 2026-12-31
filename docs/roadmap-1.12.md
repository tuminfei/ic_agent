# v1.12.0 开发计划

[Epic #158](https://github.com/tuminfei/ic_agent/issues/158) · [验收记录](v1.12-evidence.md)

基线 [v1.11.0 / 57f0af7](https://github.com/tuminfei/ic_agent/releases/tag/v1.11.0)，承接 #145。按序实施 18 项，#97、#86、#109 保留原始门槛与失败样本。阻塞项单独记录，继续独立任务。

## 共同验收
- [ ] 保持 Ruby 3.4+ 与旧 API 兼容，公开变更覆盖 RBS、迁移、英文指南、示例。Rust / Python 互操作使用固定独立向量。
- [ ] 原有 431 例与新增至少 60 例，禁网 17/91 同一集合零失败、跳过、外网请求。覆盖率整体 ≥97.5%、核心 ≥98%。两种 PocketIC 配置各两轮，九组跨平台矩阵和滚动 Ruby。
- [ ] 签名、认证、资产和异步写入独立复核。禁主网写入、静默降级和未知结果重发。停止新提交，排空池，按原身份、根、路由、DID 和请求 ID 对账后回退。
- [ ] Linux、macOS 原生结果分列，未达标的实验不进默认路径。记录 SHA、平台、环境、命令、结果和缺口。独立安装、打包摘要及 70 个示例。合并发布另行授权。

## [#159](https://github.com/tuminfei/ic_agent/issues/159) P0 · ICP-121 · Rust / Python 与 IC 协议基线

核实 ic-agent、ic-utils 0.51.0、icp-py-core 2.3.1 源包摘要、IC 0.72、Response Verification 4.0.2。重建独立向量并记录来源。

### 验收标准
- [ ] Rust/Python portable 字节、请求 ID、签名状态及异常回放一致。区分重建与历史夹具。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#97](https://github.com/tuminfei/ic_agent/issues/97) P0 · ICP-072 · 池化 p99 波动与跨环境性能复测

从 Epic #145 转入下一阶段，基线 v1.11.0 / 57f0af7。沿用原编号和验收门槛。

最终发布树的双平台原生复算，各 36,000 条。Linux x86_64 11/12，第一轮池化独立 p95 +5.78%。macOS ARM64 7/12，最大 +17.64%。1 MiB 准备耗时分别下降 98.56% 和 98.60%，这项已达标。下阶段保留准备性能，重点复现超限组和 p99，逐组达标后再关闭。保留 [此前失败与复测](https://github.com/tuminfei/ic_agent/actions/runs/52944163324)。

补充诊断见 #147。模拟 20 ms 延迟的无类型 serial16 / batch16 墙钟 −2.67% / +0.08%，进程 CPU +10.90% / +28.20%。需要在受控环境区分线程调度和实际查询成本，不能用模拟结果代替原生验收。

- [ ] 复用原生 Linux 和 macOS 环境，冻结依赖并配置原生 BLS 和本地 PocketIC。在无竞争负载下固定身份、counter.get 和预热，分别保留旧 hex、v1.11.0 与候选 SHA 的原始数据。
- [ ] 用 test/pocketic/typed_matrix.rb 三轮换序。默认与池化分别跑独立进程每路径 ≥1,000 条、交替每路径 ≥2,000 条。逐组以未取整值判定 p95 回退 ≤5%，保持 1 MiB 准备中位耗时降低 ≥50%。
- [ ] 对齐 HTTP、取槽、建连、调度、GC 与验签时间线，报告 p50/p95/p99、CPU、分配、GC、峰值 RSS 与吞吐。p99 先跟踪复现。保留字节、请求 ID、返回结构及丢包仅提交一次测试。

## [#86](https://github.com/tuminfei/ic_agent/issues/86) P0 · ICP-065 · 同批认证查询的 HTTP 次数与延迟

从 Epic #145 转入下一阶段，基线 v1.11.0 / 57f0af7。沿用原编号和验收门槛。

并发 4，ruby test/pocketic/replay_overlap.rb 在就绪间隔缩至 25% 的模拟下，每千条查询默认 / 池化仍需 630 / 565 次认证读取，均超出 500 次预算。下一步先验证新的同批调度方案。模型达标前保持独立认证，未证明真实传输延迟收益。

- [ ] 仅在有新调度假设时先用 `ruby test/pocketic/replay_overlap.rb` 对照历史样本。仅允许同批、同身份、同根、同路由、同认证路径的在途读取。禁止人为等待、跨批缓存和复用验签结论。
- [ ] 模型可行后在默认与池化两种传输按并发 1/4/8/16 做开关正反序测试，每档至少 1,000 条。并发 4 每条 HTTP ≤1.5 次、p95 降低 ≥15%，串行 p95 回退 ≤5%。
- [ ] 验证混合目标、身份与根隔离、轮换、错目标、缺证明、超时、取消及资源释放。经独立认证复核通过后才考虑默认关闭的入口。

## [#160](https://github.com/tuminfei/ic_agent/issues/160) P0 · ICP-122 · Candid 编解码与内存

量测嵌套 Record/Variant、Blob、区块批次、类型表、多参数。优化热点并保留字节、元素、递归预算。

### 验收标准
- [ ] 嵌套 CPU −20%、Blob 分配 −30%、区块 RSS −20%、重复类型解析 CPU −25%、多参分配 −20%。其他回退 ≤5%。64 KiB 至 16 MiB 仅离线。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#161](https://github.com/tuminfei/ic_agent/issues/161) P0 · ICP-123 · Certified Identity 与 sender_info

验证 Canister Signature 公钥、签发者、子网、证明、委托链及属性绑定。覆盖 Query、Update 和离线签名。

### 验收标准
- [ ] 独立 Rust 正例，错误根、过期、cloud_engine、错误签发者、篡改拒绝。未验证属性不得被信任，需专项复核。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#162](https://github.com/tuminfei/ic_agent/issues/162) P0 · ICP-124 · HTTP Response Verification V2

固定 Rust 4.0.2 验证器并对照精确路径、受支持通配、请求参数和认证头。

### 验收标准
- [ ] 正反例与独立验证器一致，篡改、未知表达式、错根及过期拒绝，不降级。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#163](https://github.com/tuminfei/ic_agent/issues/163) P0 · ICP-125 · HTTP Gateway 与 Streaming Callback

封装 http_request、回调、字节分块及调用预算，显式处理 upgrade。

### 验收标准
- [ ] 回调只能访问原 Canister，拒绝循环和超限，完整验证后才返回可信正文，GET 不自动更新。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#164](https://github.com/tuminfei/ic_agent/issues/164) P0 · ICP-126 · 动态路由、健康检查和并发预算

在 RouteProvider 上增加可选刷新、健康状态、延迟评分、节点与全局配额，显式启停。

### 验收标准
- [ ] 模拟轮换、熔断、过载和并发关闭，超时可退出，资源释放，未知写入不重发。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#165](https://github.com/tuminfei/ic_agent/issues/165) P0 · ICP-127 · ICRC-3 增量同步与持久检查点

跨 Archive 分页追赶，检查点绑定网络和 Ledger，验证连续性后消费，业务成功后推进。

### 验收标准
- [ ] 官方 Ledger 和两个 Archive、长历史、重启、断链、缺块、错误网络和回调失败回归。Index 不作为结算证明。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#109](https://github.com/tuminfei/ic_agent/issues/109) P1 · ICP-081 · HTTP/2 吞吐与尾延迟复测

从 Epic #145 转入下一阶段，基线 v1.11.0 / 57f0af7。沿用原编号和验收门槛。

以 gzip -dc docs/benchmarks/1.11.0-tls*.jsonl.gz 中的三个文件逐个交给 ruby test/http2/report.rb 复算。TLS 5 ms，并发 8 / 16 吞吐变化依次为 −8.32% / −4.83%、+33.55% / −2.32%、−14.85% / −12.80%。第三轮 p95 +14.45% / +9.42%。三轮均未同时过线。下一步定位连接、排队与流调度开销，保持 HTTP/2 仅用于测试。

- [ ] 保留同客户端双协议与 SDK 预热池三方对照，定位连接、排队及流并发成本。固定本地 TLS 5 ms、相同预热、每档每协议 ≥64 波，记录 ALPN、连接复用和流数。
- [ ] 并发 8、16 相对 SDK 预热池均需吞吐提升 ≥15%、波次 p95 回退 ≤5%。验证断流、超时、关闭、资源释放和未知写入不重发。全部通过前仅限测试目录。

## [#166](https://github.com/tuminfei/ic_agent/issues/166) P1 · ICP-128 · Certified Assets 静态资源

识别传统与新 DID，读取清单、认证下载、本地目录差异与分块恢复计划。

### 验收标准
- [ ] 固定 DID 和资源摘要，路径越界、冲突、篡改拒绝，预览不写入，默认不删除。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#167](https://github.com/tuminfei/ic_agent/issues/167) P1 · ICP-129 · ICRC-21、25、49 钱包授权

实现授权说明、Signer 交互与请求响应绑定，跟踪 ICRC-112 草案。

### 验收标准
- [ ] 授权说明按 Update 显式处理，拒绝目标、方法、参数、会话错配。授权展示不触发交易。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#168](https://github.com/tuminfei/ic_agent/issues/168) P1 · ICP-130 · Management 与 Cycles Wallet

版本探测、64/128 位适配、控制人、托管人、事件及托管清单，状态与日志配置预览。

### 验收标准
- [ ] DID 往返、权限、预算和旧版兼容。变更与预览分离，未知结果保留回执。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#169](https://github.com/tuminfei/ic_agent/issues/169) P1 · ICP-131 · 公共 Canister、Bitcoin 与跨链

固定目录对象批量余额与能力查询，完善 BTC、桥接状态、治理、预言机及 RPC 类型化读。

### 验收标准
- [ ] 整数金额，拒绝错链及非法目标，部分失败保留索引，不按符号路由或自动赎回。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#170](https://github.com/tuminfei/ic_agent/issues/170) P1 · ICP-132 · AI Session 与工具预算

封装 Prompt/Chat、多轮会话、工具 Schema、轮次/费用/时间预算、取消。

### 验收标准
- [ ] 模拟过期、超费、重复工具及畸形响应。模型输出不能执行签名、支付或管理操作。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#171](https://github.com/tuminfei/ic_agent/issues/171) P1 · ICP-133 · Candid Codegen、RBS 与 CLI

改进 Record、Variant、Tuple、递归、Blob 和异步类型生成，提供 DID 检查、差异及只读诊断命令。

### 验收标准
- [ ] 确定性生成、名称冲突保护、Steep 正反例、非法 DID 拒绝，默认无写入。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#172](https://github.com/tuminfei/ic_agent/issues/172) P1 · ICP-134 · Rails 持久化与后台同步

提供 Rails Service、Active Job、持久检查点和账本幂等导入案例。

### 验收标准
- [ ] 真实 SQLite、重启、并发抢占和回滚，模拟网络边界，SDK 不依赖 Rails。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。

## [#173](https://github.com/tuminfei/ic_agent/issues/173) P0 · ICP-135 · Ruby 兼容、示例、文档与发布验收

维持 3.4+，补齐示例、英文指南、迁移、RBS、生产部署指南、AGENTS、RDoc 与发布记录。

### 验收标准
- [ ] ≥70 个示例，覆盖率和测试符合 #158，跨平台及原生结果分列，独立安装、无 Git 构建、摘要和回退验证。
- [ ] 遵守 #158 共同门槛，记录 SHA、环境、命令、结果及遗漏项，未通过保留开放。
