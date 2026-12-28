# [Agent Performance & Async · #55](https://github.com/tuminfei/ic_agent/issues/55)

[设计依据和 Rust、Go 对照](decisions/0002-agent-concurrency.md) · [验收基线](../ACCEPTANCE.md) · [迁移](migration.md)

开发基线 10424ee，直接复用 #45 的二进制 Candid 和协议分层。#47 的 AST 在独立分支。子项按下表排序、独立复核，P0 未获复核前不发布后续能力。

| 任务 | 依赖 | 交付与验收 |
| --- | --- | --- |
| [ICP-044 P0](https://github.com/tuminfei/ic_agent/issues/56) 更新 nonce 与请求上下文隔离 | 依赖 #42 的请求边界 | 固定时钟、匿名身份和递增二进制工厂，每次独立更新调用一次，ID 不同。非法 nonce 在发送前失败。默认 nil 保留兼容。同一在途调用更换 Agent 配置不影响后续验证。 |
| [ICP-045 P0](https://github.com/tuminfei/ic_agent/issues/57) 统一期限和未知结果恢复 | 依赖 ICP-044 | 签名和提交计入单调期限，签名前后过期零提交，保留旧 timeout: 0。断连、慢验证和超时保留原 ID，仅提交一次，回放 U1–U5。 |
| [ICP-046 P1](https://github.com/tuminfei/ic_agent/issues/58) 更新回执、可取消等待和恢复 | 依赖 ICP-045 | submit_update、resume_update 共享协议逻辑。已认证 200 无轮询，202 延迟查询，取消某一等待者不影响其他等待者，重复等待复用终态。禁止持久化信封。 |
| [ICP-047 P1](https://github.com/tuminfei/ic_agent/issues/59) 有界并发查询 | 依赖 ICP-045 | query_many 仅走查询路径。乱序、单项失败、排队超时按输入索引归位，限制线程数并完成回收。保留默认验签。 |
| [ICP-048 P1](https://github.com/tuminfei/ic_agent/issues/60) HTTP 连接复用与只读退避 | 依赖 ICP-045 | 可选有界持久连接，验证连接归还、异常替换、关闭、429/503 抖动退避和写入零重试。 |
| [ICP-049 P2](https://github.com/tuminfei/ic_agent/issues/61) 减少重复接口和认证工作 | 依赖 ICP-047 | 复用冻结的包内接口描述符，隔离递归类型。评估并发子网读取合并，验证 C1–C4、跨根隔离和轮换，未经独立复核不启用认证缓存。 |
| [ICP-050 P2](https://github.com/tuminfei/ic_agent/issues/62) 并发基准与异步适配器决策 | 依赖 ICP-046–049 | 断网与回环 PocketIC 分开，测 1/4/8/16 并发、吞吐、延迟分位数、线程和 HTTP 次数。根据测量决定 Future/Fiber。双种子、安装、RBS 和独立评审后验收。 |

## 验证与回退

1. 先用锁定的 Ruby 和 Bundler 做 BUNDLE_FROZEN=true bundle check。Docker --network none 中先执行 ruby test/offline_test.rb，然后运行 bundle exec rspec --seed 17 spec/ic_agent/async_spec.rb spec/ic_agent/protocol_spec.rb spec/ic_agent/agent_spec.rb spec/ic_agent/http_transport_spec.rb。固定 expiry 和二进制 nonce、模拟 CBOR 和状态树均为合成数据。测试桩只证明协议分支，真实验签另验。
2. 执行 bundle exec rake verify，核对 17、91 的非空 ID 集、跳过、出站审计和安装。执行 bundle exec ruby test/types/inventory.rb 和 bundle exec rake test:types。发布前按 ACCEPTANCE.md 执行各平台矩阵。
3. [PocketIC 环境](../test/pocketic/README.md) 单独使用临时回环实例。每轮初始值 0，写入一次，重复等待仍为 1。按并发度分组读取，所有签名通过、返回 1，验证拒绝路径。记录机器、样本量、时延和 HTTP 数。小样本不据此设置生产默认值。
4. 任何重复写入、无效证明成功、线程泄漏或签名变化均阻断合并。维护者停止接收新任务、等待在途读取结束、关闭池，以原身份和有效路由按原 ID 查询所有未决写入。恢复默认传输与同步入口，保留离线保护。禁止为对账重新提交。
