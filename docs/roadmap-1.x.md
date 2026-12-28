# ic_agent 1.0.1 与 1.1.0 实施及验收

[Epic #37](https://github.com/tuminfei/ic_agent/issues/37) 从 v1.0.0 的 dd28cf0 开始。按顺序提交两个 PR。第二个以第一个的提交为基线，评审时只看增量。保留 ic_agent、IcAgent、Ruby ≥3.4、原有关键字与位置参数。版本号用于构建候选包。合并和发布分别决策。

## 第一阶段 · v1.0.1

| 任务 | 交付 | 验收 |
|---|---|---|
| [ICP-031](https://github.com/tuminfei/ic_agent/issues/38) | gemspec 与锁文件 | bls12-381 0.3.1 → 0.5.0、h2c 0.2.1 → 0.4.0、ruby-enum 0.9.0 → 1.2.1、rubyzip 3.9.0 → 3.10.0。回放签名、正常及拒绝证书，单独复核信任链 |
| [ICP-032](https://github.com/tuminfei/ic_agent/issues/39) | 源码树下的原生依赖检查和安装文档 | 模拟缺失 aclocal 和系统库，分别验证默认构建和系统库路径。预检不下载或安装软件 |
| [ICP-033](https://github.com/tuminfei/ic_agent/issues/40) | 版本、打包与安装回归 | 从源码读取预期版本，独立消费者加载包内文件，重放旧 Principal、Candid 和示例 |

保留 RSpec 3.13 需要的 diff-lcs < 2。保留原生签名库和现有 Faraday 范围。h2c 仍需要 ecdsa。移出锁文件的 bigdecimal、i18n 和 concurrent-ruby 若由应用使用，应用应显式声明。使用旧依赖约束的消费项目应先在分支重新解析，检查冲突并保留旧锁。

## 第二阶段 · v1.1.0

| 任务 | 交付 | 验收 |
|---|---|---|
| [ICP-034](https://github.com/tuminfei/ic_agent/issues/41) | Candid 以二进制读写，旧 hex 入口仅在边界转换 | 类型表、Unicode、整数、空值、递归类型、函数与服务引用、非法输入、截断、深度和字节上限。两种入口结果一致 |
| [ICP-035](https://github.com/tuminfei/ic_agent/issues/42) | Agent 协调身份、传输与认证，协议模块处理请求、状态和期限 | 按 [U1–U5 和 C1–C4](../ACCEPTANCE.md) 重放。未知结果不重交，保留有效路由和原 ID，认证失败不得返回业务值 |
| [ICP-036](https://github.com/tuminfei/ic_agent/issues/43) | 固定样本的性能、覆盖和接口报告 | 同机同锁，预热后五轮中位数。1 MiB 文本的二进制往返吞吐目标提高 30%，进程峰值内存目标下降 30%。同时复测小消息，超过 10% 退化需解释。整体及核心覆盖目标 95% 和 98%，记录实际分母和差距 |

## 每版验证和回退

1. 核对 Ruby、Bundler、冻结依赖及任务清单。断网运行 ruby test/offline_test.rb、bash test/rake_groups.sh 和 bundle exec rake verify。种子 17 与 91 的用例 ID 一致，零失败、待执行与出站请求。
2. 执行 test:coverage、test:types、build、test/package_check.rb，检查 RBS、Steep 正反例和 RuboCop Lint 增量。[跨 SDK 语料](../test/interop/README.md) 同时验证实时证书与归档样本。
3. 回环运行 test:integration 两次全新 PocketIC。Linux x86_64、Linux ARM64、macOS ARM64 各运行 Ruby 3.4、4.0、4.1。证据以最新提交为准。失败和缺失项分开记录，禁止主网写入。
4. 子 Agent 独立检查各版差异，复现问题并补回归。保留失败记录、修复提交和复测结果。未达目标需记录剩余风险并保留议题。
5. 依次回退 1.1.0、1.0.1 的变更并恢复匹配的 gem 与锁文件。先按原请求 ID 对账，禁止重放未决更新。

DID 缓存、标准模块拆分、异步调用与可选 gem 另行规划，不进入这两个 PR。

### 大消息基准复现

将 1.1.0 的 test/candid_benchmark.rb 复制到临时目录。在两个工作树中交替运行
`/usr/bin/time -l bundle exec ruby /tmp/candid_benchmark.rb`，使用同一 Ruby 和依赖。
macOS 的 maximum resident set size 单位为字节，包含解释器、Bundler、SDK 和垃圾回收。
Linux 可用 /usr/bin/time -v 并将 KiB 转为字节。每版独立启动五次，每次预热 5 次、计时
25 次。断言长度与解码内容一致，分别取吞吐和峰值中位数。小消息另跑
`bundle exec ruby test/benchmark.rb`。仅比较同一机器同一组输入。
