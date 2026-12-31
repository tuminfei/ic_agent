# v1.11.0 开发计划

[Epic #145](https://github.com/tuminfei/ic_agent/issues/145) · 基线 v1.10.0 / fd6f443 · [开发记录](v1.11-evidence.md)

按下表顺序实施。验收未通过的条目保留原编号和指标，不影响独立任务。以下是目标，实际状态以开发记录和 GitHub 为准。

| Issue | 优先级 | 模块 | 实施方案 | 验收标准 |
|---|---|---|---|---|
| [#146](https://github.com/tuminfei/ic_agent/issues/146) | P0 | Rust / Python 互操作与上游基线 | 复核 ic-agent/ic-utils 0.51、icp-py-core 2.3.1 及源包 SHA、IC 0.72。固定独立生成器和向量，扩展嵌套 Variant、大 Blob、请求与拒绝回放，记录各端实际能力。 | 禁网验证双向字节、请求 ID、异常向量及既有签名与认证夹具。区分历史回放、重新构建及不支持项。 |
| [#97](https://github.com/tuminfei/ic_agent/issues/97) | P0 | 原生性能 | 双平台三轮换序，分传输记录 36,000 条查询和单独的 p99 时间线。 | 每平台 12 组 p95 回退均 ≤5%，1 MiB 准备中位耗时降低 ≥50%。 |
| [#147](https://github.com/tuminfei/ic_agent/issues/147) | P0 | Candid 类型复用与内存优化 | 先量测 Actor 和内置方法签名开销，按 DID 内容隔离不可变编译结果，限制容量和字节，保留递归及资源预算。 | 同环境对照 v1.10.0，重复初始化耗时降 ≥40%、类型分配降 ≥30%、复杂编解码 CPU 降 ≥20%、大 Blob 峰值 RSS 降 ≥15%，其他路径回退 ≤5%。检查并发、污染、驱逐、两 Actor 和字节互操作。 |
| [#86](https://github.com/tuminfei/ic_agent/issues/86) | P0 | 认证读取 | 先回放查询就绪间隔，模型通过后仅合并同批、同身份、同根、同路由和路径的在途读取。 | 并发 4 每条 HTTP ≤1.5，p95 降 ≥15%，串行回退 ≤5%，独立验证每份响应。 |
| [#148](https://github.com/tuminfei/ic_agent/issues/148) | P0 | HTTP Response Verification V2 | 实验只读入口。固定 Rust ic-response-verification 版本和向量，校验认证头、表达式、请求、响应、路径及 IC 证书。严格限定支持范围。 | 独立 Rust 正例通过，错误根、时间、目标、路径、头部、状态、正文篡改或未知表达式失败关闭。未获独立认证复核前不转稳定。 |
| [#149](https://github.com/tuminfei/ic_agent/issues/149) | P0 | ICRC-3 官方 Ledger 和 Archive 验证 | 固定官方 Wasm 版本与摘要，PocketIC 创建真实 Ledger 和两个 Archive。受限分页并验证链头、区块和恢复位置。 | 跨两归档连续读取，覆盖链头变化、重复、断链、篡改、缺证明、超请求或字节预算。Index 不作证明，缺官方集成证据保持实验。 |
| [#150](https://github.com/tuminfei/ic_agent/issues/150) | P0 | Bitcoin Canister 只读客户端 | 核实目标、网络、认证 DID，区分原生 BTC、ckBTC、代理。按可用方法提供余额、UTXO、确认数、分页、费率及区块头。 | 整数 satoshi，拒绝错误网络、地址、重复 UTXO、无进展及超预算，验证查询路由和零广播。交易与私钥管理不纳入，资产独立复核。 |
| [#151](https://github.com/tuminfei/ic_agent/issues/151) | P1 | 公共 Canister 分类与服务封装 | 固定来源与 DID，补 NNS 分页、SNS 列表、CMC 汇率证明、XRC/EVM 响应、Solana 代理、桥接状态和资产能力查询。 | 分类漂移检测、分页、过期或错误证明、代理局部失败、限额及错误链测试。区分查询、更新与代理，预览零付费零写入。 |
| [#152](https://github.com/tuminfei/ic_agent/issues/152) | P1 | Management 新接口和 Cycles Wallet | 以 IC 0.72 DID 为准，封装指标、日志内存、HTTP Pricing V2、Flexible Outcalls、P-256 代理参数和 Wallet 兼容适配。 | DID 往返和边界错误测试，验证权限、路由、费用上限与旧版 API。仅 Canister 可调的请求不得经 Agent 直接提交。 |
| [#153](https://github.com/tuminfei/ic_agent/issues/153) | P1 | 异步任务背压与生命周期 | 扩展 QueryPool 的有界队列、等待全部或任一、按完成顺序消费、取消、截止时间、统计和关闭。更新恢复沿用回执。 | 压力、队满、超时、部分失败索引、取消、并发关闭及资源释放测试。丢回复仅凭原 ID 恢复，提交一次，异步写入专项复核。 |
| [#109](https://github.com/tuminfei/ic_agent/issues/109) | P1 | HTTP/2 | 本地 TLS 5 ms，SDK 池和 HTTPX 双协议，正反序预热。 | 并发 8、16 各 64 波吞吐均升 ≥15%，p95 回退 ≤5%，错误、关闭及资源回收通过。 |
| [#154](https://github.com/tuminfei/ic_agent/issues/154) | P1 | AI Canister 类型与预算 | 核对 LLM DID，提取消息、响应、工具白名单、参数验证、代理预算和多轮示例。 | 模拟合法和畸形响应、未知工具、超时及预算不足。模型输出不能触发签名、支付或管理操作，无实际付费。 |
| [#155](https://github.com/tuminfei/ic_agent/issues/155) | P1 | Rails 持久化恢复 | 独立 Rails 应用使用 Active Job、Active Record 和 SQLite 存储回执，覆盖初始化、抢占、进程恢复、连接清理和脱敏。 | 真实 Rails 启动、重启及双 Worker 竞争，丢回复后原 ID 查询、提交一次，无密钥日志，Gem 不依赖 Rails。 |
| [#156](https://github.com/tuminfei/ic_agent/issues/156) | P0 | 示例、文档与发布验收 | 补齐 ≥50 个可执行示例、SDK 英文指南、迁移、README、RBS、RDoc、路线图及变更记录。核对独立安装和回退。 | 禁网 17/91 同一用例集无失败、跳过或外网，PocketIC 两轮，九组 CI 与滚动 Ruby，双平台性能分列，专项复核。未达标不关闭，合并和发布另行授权。 |
