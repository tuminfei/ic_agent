# ic_agent v1.4.0 更新提案

2026-12-29 UTC · 基线 [v1.3.0](https://github.com/tuminfei/ic_agent/releases/tag/v1.3.0)（c7285fa），[Epic #72](https://github.com/tuminfei/ic_agent/issues/72) 已完成。[Epic #79](https://github.com/tuminfei/ic_agent/issues/79) 已立项，#80–#84 顺序实施。工期和指标为计划。实际结果见[本地验收记录](v1.4-evidence.md)。

**优先交付可恢复的大 Wasm 升级。** Ruby 服务能预检本地文件，按需上传缺块，安装后核对认证模块哈希，并能在明确授权后从快照恢复。第二条线优化重复查询的网络往返。两条线分别验收和回退。

## 上游与现状

与 [1.3 规划](roadmap-1.3.md) 相比，核查日未发现更新的以下发布基线。实施开始和发布前各复查一次，记录版本、提交、规范日期、管理 DID 摘要和对应夹具。规范更新不代表所有网络或本地副本均已启用。

| 参照 | 已有能力 | 差距与决策 |
| --- | --- | --- |
| [Rust ic-agent 0.51.0](https://docs.rs/ic-agent/0.51.0/ic_agent/agent/struct.Agent.html) 与 [ic-utils 0.51.0](https://docs.rs/ic-utils/0.51.0/ic_utils/interfaces/management_canister/struct.ManagementCanister.html) | Ruby 已有签名查询、更新恢复、边界节点发现、普通 install_code 和认证 module_hash | [管理 DID 描述](../lib/ic_agent/interfaces/ic.json) 已含分块和快照方法，[Management](../lib/ic_agent/standards.rb) 尚未开放。补齐调用、路由、回执和验收。子网查询便利方法、延迟感知路由单列 |
| [Go v0.9.2 稳定版](https://github.com/aviate-labs/agent-go/releases/tag/v0.9.2) 与 [v0.10.0-alpha](https://github.com/aviate-labs/agent-go/releases/tag/v0.10.0-alpha) | Ruby 已有固定解码限制、批量取消、P-256、代码生成、子网指标 | 参考 alpha 的 [解码预算](https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/candid/decode.go)、[单请求取消](https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/query.go) 和 [子网枚举](https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/subnet.go)。先做预算。稳定版、预发布版分别跑兼容向量 |
| [IC 接口 0.72.0](https://docs.internetcomputer.org/references/ic-interface-spec/changelog/) | 已支持认证时间戳、日志与指标、历史 args_hash 新旧结构 | 预检 Wasm 导入 200、导出 1,100 上限。部署后核对参数摘要和模块哈希。历史记录可能没有 args_hash。保留现有 status v2、query/read_state v3、call v4 |

## 先解决两个实测瓶颈

1. [VecClass](../lib/ic_agent/candid/constructed.rb) 逐元素编码、拼接和解码，[Pipe](../lib/ic_agent/candid/pipe.rb) 累计限制 1,000,000 个元素。blob 当前编译为 vec nat8。即使外层使用 encode_bytes，内部仍逐字节创建对象。
2. [Agent](../lib/ic_agent/agent.rb) 每次开启验签的查询再读取一次 subnet。[历史回环](v1.3-evidence.md) 每条 2 次 HTTP，可选原生验证器配池时串行吞吐 161.22 次/秒，并发 4 为 97.45 次/秒。先量化排队、证书、网络和 GC，再决定并发。历史数据比较了不同版本和验证后端，不能单独归因给连接池或外推到主网。

本次补测在 macOS arm64、CRuby 4.0.10、Bundler 4.1.4、冻结依赖、sandbox-exec 禁网下执行。先通过 ruby test/offline_test.rb，再加载 spec/support/offline 和 SDK。单个 BaseTypes.vec(BaseTypes.nat8)，值为 Array.new(n, 123)。事先准备输入和编码结果，分别调用 Candid.encode_bytes 和 Candid.decode_bytes，预热一次，每轮先 GC.start，取五轮单调墙钟与 GC.stat(:total_allocated_objects) 差值中位数，计时外核对结果。

| 输入 | 编码耗时 / 分配对象 | 解码耗时 / 分配对象 |
| --- | --- | --- |
| 64 KiB | 11.690 ms / 131,140 | 20.635 ms / 196,682 |
| 1 MiB | 241.460 ms / 2,097,220 | 首次即触发 Candid collection limit |

这是单机离线微基准。1 MiB 可编码，旧数组解码受限。该结果不表明上传请求失败，也不代表网络延迟。

## 建议实施顺序与验收

### ICP-061 · P0 · 基线与发布文档（2–3 人日）

修正 README、英文指南、迁移说明和 CHANGELOG 中 1.3 仍标为开发版、安装示例固定 1.2 的现状。核对已发布 gem 和示例。建立可复跑脚本，保存 64 KiB、1 MiB、嵌套 blob、纯 Ruby/原生 × 默认传输/连接池的原始记录。用同一提交和后端逐项比较。记录 SHA、锁、运行时、平台、样本数、CPU、RSS、分配、GC、HTTP 次数、失败分类、p50/p95/p99 和吞吐。

### ICP-062 · P0 · Candid 二进制路径与预算（4–6 人日）

对明确选择二进制的 vec nat8 增加 ASCII-8BIT String 输入输出，使用整段读写。保留旧数组、hex、嵌套记录与默认返回类型。按请求累计 blob 字节、容器元素和嵌套深度，保留现有输入上限。长度校验先于分配，普通向量仍受原限制。预算随请求传递，不修改进程全局状态。

验收覆盖空值、非 UTF-8、截断、嵌套累计、边界前后、类型不匹配和并发隔离。与 Rust、Go 固定字节向量互验。1 MiB 二进制往返成功，相对原数组编码耗时降低至少 80%、对象分配降低至少 95%。单列数组转字符串费用。旧路径 p95 回退超过 5% 时复测归因。

### ICP-063 · P0 · 分块安装与部署核验（6–9 人日）

按 [管理接口](https://docs.internetcomputer.org/references/ic-interface-spec/management-canister/) 与 [有效路由规则](https://docs.internetcomputer.org/references/ic-interface-spec/https-interface/) 实现 upload_chunk、stored_chunks、install_chunked_code、clear_chunk_store。提供只读计划和显式执行两个入口。预检原始 Wasm 与有界 gzip 解压后的模块结构，按规范版本校验容量和导入导出数量。预检不能保证副本接受。

- 分块读文件，限制在途块数。上传和查块指向存储 canister，安装指向 target_canister。独立存储须与目标同子网。整包摘要取实际提交字节，保留有序块哈希和重复块位置，只传缺块，核对返回哈希。默认不清理共享存储。
- 每次写入均暴露原身份标识、有效路由和请求 ID。超时后先恢复状态，无法判定时向调用方返回未决结果。禁止自动重装。日志和恢复记录不含签名信封、密钥或初始化参数。
- 成功后用 SystemState.canister_module_hash 核对认证结果。另查 canister_info 的对应部署记录和可用的 args_hash。模块哈希相同不能单独证明某次升级成功。区分证明不完整、尚未观察到、摘要不符、历史字段缺失。

验收用 PocketIC 实测普通和分块升级，覆盖重复块、中断续传、错路由、权限、哈希不符、超限边界和丢响应。相同未决安装提交次数必须为 1。用大文件记录峰值 RSS，验证固定并发下缓冲随块大小和在途数增长。无法复现的场景单列模拟证据。

### ICP-064 · P1 · 快照与显式恢复（4–6 人日）

封装 take/list/load/delete_canister_snapshot。按[官方快照指南](https://docs.internetcomputer.org/guides/canister-management/snapshots/)提供先停止、确认停止、创建、升级、验证、按需恢复的示例。默认不自动停机、卸载、覆盖、恢复或删除。说明 cycles 开销、权限和恢复对内存、认证数据及块存储的影响。链外副作用不会回滚。

验收在 PocketIC 写入测试状态，创建快照，变更代码和数据，显式恢复后核对业务读数、认证模块哈希与运行状态。覆盖错误 ID、权限、替换与删除、恢复响应丢失。快照跨环境导入、导出另立项。

### ICP-065 · P1 · 同批认证查询去重实验（4–6 人日）

仅对同一批次、相同有效目标、身份、根、路由与验证配置下重叠的 subnet 读取合并在途请求。默认关闭，无跨批缓存。不可变证据独立检查目标、时间与委托，逐条核验请求 ID 和节点签名。取消单个等待者不影响其他查询。密钥轮换、过期、缺证明、错误目标均不得放行。独立认证复核通过后才可提供开关。

验收在同机 PocketIC 并发 1/4/8/16 每档至少 1,000 条验签查询。并发 4 同目标每条平均 HTTP 请求目标不超过 1.5 次，p95 降低至少 15%，串行回退不超过 5%。混合目标、超时、轮换单列。达不到收益或信任条件则保留逐条读取，推迟实验，不降低验签要求。

## 发布边界

- 预计 20–30 人日，含测试与文档，不含独立评审和 CI 排队。061–063 是最小交付范围。064、065 可独立延期。后续优先评估子网枚举和单请求取消，再按实际需要安排快照迁移、延迟感知路由、HTTP 资产认证与有界流。暂不引入新的异步框架。
- 保持 CRuby >= 3.4，开发固定 4.1.0，Linux x86_64、Linux arm64、macOS arm64 × 3.4、4.0、4.1，另跑浮动补丁。按 [ACCEPTANCE](../ACCEPTANCE.md) 先断网自检，再跑种子 17/91，要求用例 ID 集非空且一致，零失败、跳过、出站。验证 RBS、Steep、CLI、独立安装、跨语言夹具及适用的独立专项复核。禁止主网写入。
- SDK 回退先停接新请求，按原身份、有效路由和请求 ID 对账，关闭池并恢复 1.3.0 与锁文件。SDK 降级不会恢复 canister 状态。合并、发布分别授权。
- 工程规则集中在 [AGENTS.md](../AGENTS.md)。建议补充版本基线查找方式、二进制预算、部署恢复和性能证据要求。按 [Claude Code 文档](https://code.claude.com/docs/en/memory) 核查团队环境，旧版或不能直接加载时才用 CLAUDE.md 导入 @AGENTS.md，避免维护两套规则。
