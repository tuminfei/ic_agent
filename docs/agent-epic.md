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

## 本地证据 · 2026-12-28

Codex 在 feat/epic-55-agent-async 上实施。P0 为 61abce2，P1 为 388ba1c，P2 为 0e883dfa05673e83276bb34c25976ca5d93d5107。基线是 #44、#45、#46 合并后的 main 10424ee。原始探测与最新分支的证据分开，以下均未独立复核。

- macOS ARM64，Ruby 4.0.7、Bundler 4.1.4，临时 gem 目录。用 rbsecp256k1 6.0.2 随附的 libsecp256k1 0.8.0 构建。锁文件 SHA-256 为 5064f900388e02735cc8662d259d0524bae5026f447939836b8b8455d84f8363。未修改锁文件。sandbox-exec 拒绝网络，5 个阻断自测通过。上述聚焦命令再附加 spec/ic_agent/protocol_edges_spec.rb 和 spec/ic_agent/standards_spec.rb，seed 17 通过 57/57。原 100 毫秒的慢提交和慢认证测试在高负载下出现签名阶段先超时，已改为 1 秒期限、5 秒阻塞，保留一次提交与原 ID 断言。独立的慢 nonce 工厂测试验证准备超时零提交。
- bundle exec ruby test/types/inventory.rb 覆盖 233 个消费方法和 45 个常量。RBS 3.9.5 解析通过。gem build ic_agent.gemspec 与 ruby test/package_check.rb 校验 64 个文件。测试包 SHA-256 为 db349846d8567def00283fe02c7ae037cc38947e7de772dcc7bf1933f5f0ee7f。仓库外新 GEM_HOME 使用临时 GEM_PATH 已安装的依赖执行本地 gem install 和 ruby install_check.rb --installed，摘要与固定样本一致。未发布。
- 临时 PocketIC 16.0.0 二进制按 [README](../test/pocketic/README.md) 校验。首次使用自定义文件名被服务器拒绝，恢复 pocket-ic 文件名后重跑。IC_AGENT_CONCURRENCY=1 bundle exec rake test:integration 两个回环实例均通过。每轮只增加一次，回执等待两次，认证查询仍为 1。认证拒绝、无权限停止被拒和管理生命周期通过。每档 16 次验签读取、32 个 HTTP 请求，共 128 次查询。没有主网写入。

| 并发 | 模拟 32 次等待批次中位数 ms | PocketIC 每秒查询数，两轮 | PocketIC p95 / p99 毫秒，两轮 |
| --- | ---: | --- | --- |
| 1 | 849.82 | 1.18 / 0.48 | 1985 / 3884 |
| 4 | 220.11 | 1.23 / 2.06 | 6185 / 2772 |
| 8 | 144.91 | 1.60 / 1.50 | 6627 / 6559 |
| 16 | 94.60 | 1.55 / 1.69 | 10291 / 9472 |

模拟命令为 bundle exec ruby test/agent_concurrency_benchmark.rb，每次等待 20 ms，预热一次取五轮中位数。PocketIC 用每个 query_raw 的执行时间，不含排队。每组仅 16 条，最近秩 p95 与 p99 同为最大值。共享机器当时有高负载。该数据不能用于生产容量承诺或单独估算连接池收益。

保留同步入口、显式回执和有界批次。并发 16 没有稳定吞吐优势。暂缓通用 Future/Fiber、跨调用类型对象共享和子网证书缓存。跨身份、跨根、路由及轮换隔离和复核完成前，每条响应继续完整验证。后续在独占环境增加混合读写和内存采样，并分别对照默认适配器与持久连接池。

### 验收记录

- 0e883df 的 bundle exec rake verify 已通过。种子 17 和 91 各 173/173，零跳过、零出站、用例 ID 集一致。兼容性 7/7，一致性检查通过。行覆盖率 3032/3138（96.62%），按同轮逐文件数据将三个新文件计入核心后为 1795/1830（98.09%）。待 Linux 复验、远程 CI 与独立复核。
- 两个种子 ID 集 SHA-256 均为 9168c9eeea1597cbec0e2925024c7296fbcdd4242b75567c234c35e3653b80a7。bundle exec rake test:compatibility、test:conformance 和 test:types 均通过。Steep 2.2.0 正例通过，负例仅 test/types/invalid.rb 第 5 行出现预期参数错误。bundle exec ruby test/coverage.rb 初始核心为 1694/1724，补入 persistent_transport、query_batch、update_receipt 后从已核对全文件集合的原始计数重放汇总逻辑，门槛保持 98%。
- BLOCKED · Linux ARM64 Ruby 4.1.0、Bundler 4.1.4 的 Docker --network none 复测在高负载下卡在 bundle exec rspec --seed 17 聚焦组，已请求清理两个临时容器。切换到 macOS 断网完成上述验收。维护者在可用 Linux 环境复跑锁定依赖、离线双种子和平台矩阵。远端 CI、签名及认证独立复核仍未完成，#55 和子项保持开放。
