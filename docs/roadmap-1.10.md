# v1.10.0 实施与验收

[跟踪 #133](https://github.com/tuminfei/ic_agent/issues/133) · 基线 v1.9.0 / 0401687。下表是验收目标，实际执行见[记录](v1.10-evidence.md)。

| 顺序 | 模块 | 实施 | 验收 |
|---|---|---|---|
| [#134](https://github.com/tuminfei/ic_agent/issues/134) | P0 上游与性能诊断 | 固定 Rust/Python、IC 接口和 v1.9.0 基线，按运行和传输拆解尾延迟，关联 GC、排队、连接与认证事件。 | 周报和互操作夹具通过，输出分组 p95/p99、异常时间线及样本数，标明缺失指标，保留失败数据。 |
| [#97](https://github.com/tuminfei/ic_agent/issues/97) | 尾延迟 | 原生双平台三轮换序 | 每组 p95 回退 ≤5%，1 MiB 准备降低 ≥50% |
| [#135](https://github.com/tuminfei/ic_agent/issues/135) | P0 ICRC-3 认证交易 | 将实验验证器接入 Ledger 只读入口，验证认证链头、连续区块和归档，限制请求、区块、响应字节。 | 签名夹具跨两归档，错根、过期、篡改、重复、断链、超预算拒绝。PocketIC 真实归档与独立复核前标注实验，Index 不作证明。 |
| [#136](https://github.com/tuminfei/ic_agent/issues/136) | P0 公共目录漂移检测 | 比较部署记录、网络、链、合约、角色和认证 DID 字节，输出只读报告。 | 18 组映射、12 合约和 7 DID 基线通过，新增、删除、替换和字节漂移返回非零，无自动导入。 |
| [#137](https://github.com/tuminfei/ic_agent/issues/137) | P0 持久化更新回执 | 提供版本化可序列化恢复记录，绑定原发送者、目标、路由、方法、DID 与请求 ID，不存密钥或签名信封。 | 篡改上下文被拒绝，丢回复和跨进程恢复仅查状态，回环提交一次，旧 API 保持。 |
| [#138](https://github.com/tuminfei/ic_agent/issues/138) | P1 融合资产与跨链预览 | 按链校验 BTC、DOGE、SOL、ETH 及 ERC20 收款地址，补充费用、状态与预览检查。 | 覆盖 ckBTC/ETH/USDT/USDC/SOL/DOGE，错误地址和错误网络失败，整数费用，预览零写入。 |
| [#139](https://github.com/tuminfei/ic_agent/issues/139) | P1 公共服务客户端 | 按已有分类增加汇率、治理、EVM RPC 类型化调用，明确代理、直接读取与费用边界。 | 固定接口和模拟返回，测试错误、局部失败与路由，付费或代理调用不能自动发送。 |
| [#86](https://github.com/tuminfei/ic_agent/issues/86) | 同批认证 | 先回放，严禁跨批缓存 | 并发 4 每条 HTTP ≤1.5、p95 降低 ≥15%、串行回退 ≤5% |
| [#109](https://github.com/tuminfei/ic_agent/issues/109) | HTTP/2 | TLS 5 ms 双档各 64 波 | 并发 8/16 吞吐均提升 ≥15%，p95 回退 ≤5% |
| [#140](https://github.com/tuminfei/ic_agent/issues/140) | P1 Candid 性能 | 测量重复类型处理、对象分配、大 Blob 峰值，优化可证明的热点。 | 保留二进制向量、递归和限额负例，记录 CPU、分配、GC、RSS、延迟前后数据，未获益路径不启用。 |
| [#141](https://github.com/tuminfei/ic_agent/issues/141) | P1 AI 工具和预算 | 提供结构化工具调用示例，显式代理、参数白名单、费用上限与超时。 | 离线验证合法输出、未知工具、错误类型、超预算和超时，不发真实付费请求。 |
| [#142](https://github.com/tuminfei/ic_agent/issues/142) | P1 Rails 后台恢复 | 以 Active Job 示例展示回执存储、恢复、超时和终态处理，不新增运行时依赖。 | 模拟任务重试和重启，按原 ID 查询，提交数保持一次，区分模拟与真实 Rails 验证。 |
| [#143](https://github.com/tuminfei/ic_agent/issues/143) | P0 示例、文档与发布验收 | 补齐英文指南、README、迁移、RBS、变更日志、独立安装示例和回退说明。 | 至少 35 个示例，禁网双种子、独立安装、两轮 PocketIC、九组 CI、原生性能和独立复核分别记录。合并发布另行授权。 |

回退时先停止新提交、排空池，保存原身份、根、路由、DID 和请求 ID，逐笔查状态。不得因为缺少响应重发或降低验证级别。保留导出的记录和原始性能样本。
