# ic_agent 1.0 验收方案

[v1.15.0 开发计划](docs/roadmap-1.15.md) · [Epic #201](https://github.com/tuminfei/ic_agent/issues/201) · [待验收 #200](https://github.com/tuminfei/ic_agent/issues/200) · [本地证据](docs/v1.15-evidence.md)

[v1.14.0 实施与验收](docs/roadmap-1.14.md) · [Epic #191](https://github.com/tuminfei/ic_agent/issues/191) · [本地证据与缺口](docs/v1.14-evidence.md)

后续工作见 [Epic #47 · DID 解析器实施与验证](docs/did-epic.md)。

[实施顺序](ROADMAP.md) · [Epic #19](https://github.com/tuminfei/ic_agent/issues/19)

每个任务须通过本行检查及适用的专项用例。数字与实施表、GitHub 清单一一对应。全部为待执行的目标，文档提交不代表验收通过。

## 环境与执行

- 基线组固定 4f29e81、旧锁文件和隔离环境。目标组记录 Ruby 3.4、4.0、4.1 的具体补丁版、Bundler、OS、CPU 与原生库。每个 PR 在 Linux x86_64 跑三版，阶段验收再覆盖 Linux ARM64、macOS ARM64 的三版，共九组。缺环境标 BLOCKED。
- 安装依赖后禁外网。ICP-003 完成后用 `bundle exec rspec --seed 17` 和 `bundle exec rspec --seed 91` 跑默认集。集成单独放行回环地址。真实主网不参与验收。
- ICP-004 起用 `bundle exec rake -T` 核对计划入口 test:unit、test:compatibility、test:conformance、verify 和 build。ICP-014 增加 test:integration，ICP-026 纳入 Steep。未建立的入口标待建，不得把当前空默认 Rake 任务当作成功。
- 测试组必须实际收集到用例。记录总数、通过、失败、跳过和随机种子。新增 RuboCop 违规、未解释跳过和兼容回归均须为零。RC 在 Linux Ruby 4.1 对同一 SHA 合并去重行覆盖，计入未加载的 lib/**/*.rb，整体 ≥90%，Agent、Protocol、Identity、Certification、Candid 核心合计 ≥95%。例外清单需事先评审。

## [[0.3.0] Ruby 4.1、离线基线与工程环境](https://github.com/tuminfei/ic_agent/issues/20)

| 验收编号 | 操作、预期与证据 |
|---|---|
| ICP-006 | 模拟一次变化与一次重复输入，只生成一条含来源、模块、测试和优先级的待办。新会话能从 #20 找到下一项 |
| ICP-003 | 断网用两个随机种子跑默认集，外部请求及真实写入均为零。加入受控出站断言，证明遗漏的请求会使测试失败 |
| ICP-007 | 固定时间与测试身份，重复回放字节、返回类型、异常与调用参数。附样本来源和批准的差异表，无法复现项标阻塞 |
| ICP-002 | 分别用锁文件和全新消费项目安装，签名、CBOR、Principal 固定样本一致。附依赖保留、替换、移除表 |
| ICP-001 | 在三条 Ruby 线分别构建并加载 gem，3.3 消费者应被版本约束拒绝。保存版本、安装日志 |
| ICP-004 | 三版任务均为必需检查，空测试组或失败断言返回非零。保存一次失败和恢复记录，PR 无发布凭据 |
| ICP-005 | 无缓存构建后核对版本，在断网容器加载 SDK 和跑离线集。比对 gem 内容与期望清单，记录镜像摘要 |

## [[0.4.0] HTTP v3/v4、身份与证书验证](https://github.com/tuminfei/ic_agent/issues/21)

| 验收编号 | 操作、预期与证据 |
|---|---|
| ICP-008 | 注入每类失败，断言类别、原因和可用的 request_id。错误输出无请求正文或签名材料，进程中断正常传播 |
| ICP-009 | 回放 00/80/ff 字节、429、503 和断连，断言字节不变、重试有界、更新不自动重发。附调用次数 |
| ICP-013 | 用临时身份往返 PEM，比较 sender 与参考 SDK 验签结果。过期或目标不符的委托拒绝，inspect 与日志脱敏 |
| ICP-012 | 执行 C1–C4，记录固定样本、验证类别和独立复核意见。缺失证据不得作为已认证值 |
| ICP-010 | 表驱动校验 HTTP 方法、路径、有效 ID、CBOR 和响应类型。非法 subnet 调用不出站，失败不静默降级 |
| ICP-011 | 执行下方 U1–U5，检查终态、请求次数和时间上限，附事件序列。对已处理的请求不得再提交 |
| ICP-014 | 两次独立启动 Counter 均从 0 开始，更新后读到 1。验证拒绝、认证状态、异常清理和无残留进程 |

## [[0.5.0] Candid 类型、DID 与 Actor](https://github.com/tuminfei/ic_agent/issues/22)

| 验收编号 | 操作、预期与证据 |
|---|---|
| ICP-015 | 覆盖整数边界、空值、嵌套 variant、递归 record 和非法引用。断言类型关系及明确错误 |
| ICP-016 | 跑固定向量，双向解码语义一致。截断、超限和非法标签产生可预测异常。旧 hex 样本全通过 |
| ICP-017 | 同一服务四种来源得到等价方法表。显式 DID 零请求，非法显式输入不静默回退，缺失时报告来源 |
| ICP-018 | 两个同名异签名 Actor 并行和交替各调用 100 次，路由和解码零串扰。保留名不覆盖 Ruby 方法 |

## [[0.6.0] ICRC-1/2 与系统 Canister](https://github.com/tuminfei/ic_agent/issues/23)

| 验收编号 | 操作、预期与证据 |
|---|---|
| ICP-019 | 本地模拟账本测试元数据、余额、大整数转账、余额不足和重复响应，核对每笔余额差与费用，浮点输入被拒 |
| ICP-020 | 固定本地时间，核对授权前后、代扣、过期和不足。失败时无额外扣款，核对账本及额度快照 |
| ICP-021 | 本地创建、查询、停止并清理测试 canister。未授权及不支持的方法返回对应错误，附路由表 |
| ICP-022 | 本地夹具核对整数单位、费用、拒绝和旧 Wallet 返回类型。逐项说明两套接口不等价处 |

## [[0.7.0] 区块归档、NFT 与 Governance](https://github.com/tuminfei/ic_agent/issues/24)

| 验收编号 | 操作、预期与证据 |
|---|---|
| ICP-023 | 对照跨两个归档的固定序列，验证空页、末页、重复页和不可用归档。无漏重，错误可定位 |
| ICP-024 | 本地验证授权前拒绝、授权后成功、撤销后拒绝，以及批量部分失败的索引和所有权 |
| ICP-025 | 离线解码提案、神经元、缺失字段和未知变体，核对旧返回契约。仅用夹具，不投票 |

## [[0.8.0] RBS、示例与性能基准](https://github.com/tuminfei/ic_agent/issues/25)

| 验收编号 | 操作、预期与证据 |
|---|---|
| ICP-026 | 对照 API 清单差集为空，Steep 正例通过，独立错误样例按预期失败。附清单和检查日志 |
| ICP-027 | 在仓库外安装包后逐个运行示例，核对输出、链接和类型说明。无真实身份、主网写入或源码路径依赖 |
| ICP-028 | 同机预热后各跑五轮取中位数。吞吐下降或分配增加超过 10% 时复测并提交解释和复核决定 |

## [[0.9.0] 跨 SDK 一致性与候选版验收](https://github.com/tuminfei/ic_agent/issues/26)

| 验收编号 | 操作、预期与证据 |
|---|---|
| ICP-029 | 执行 X1–X3 和全平台矩阵，支持向量全通过，未解释差异为零。附覆盖率、版本与可重放语料 |

## [[1.0.0] 迁移、打包与发布决策](https://github.com/tuminfei/ic_agent/issues/27)

| 验收编号 | 操作、预期与证据 |
|---|---|
| ICP-030 | 执行 R1–R3，附包摘要、全新安装、迁移、回退和维护者结论。仅记录发布决定，不执行发布 |

## 专项用例

| 编号 | 输入及步骤 | 必须观察到的结果 |
|---|---|---|
| U1 | v4 返回 200 replied，证书内请求状态分别为 replied 和 rejected | 先验证再读取对应终态，外层 200 不代表业务成功 |
| U2 | 202 空体，随后 received、processing、replied | 一次 call，后续仅 v3 read_state，使用原 ID，结果与 U1 成功样本一致 |
| U3 | 200 non_replicated_rejection 与认证拒绝分别回放 | 区分来源，保留拒绝码和消息，不伪造认证结论 |
| U4 | 发送后断连，状态持续 unknown 到期限 | 总提交数为一，保留 ID 和结果未知状态，可继续查询 |
| U5 | done 无结果、畸形 CBOR、证书验证失败 | 三类错误可区分，无成功值，不切换到旧请求重发 |
| C1 | 分别加载主网固定根与本地测试根，交叉回放 | 正确来源通过，错根失败，远端 status 无法替换主网信任根 |
| C2 | 旧范围和分片范围各测试下界、上界、范围外及缺失委托证据 | 合法边界通过，越界和缺失拒绝，子网范围读取路由正确 |
| C3 | 固定时钟，回放有效、过期、未来超容差证书和缺失树路径 | 时间策略按记录阈值执行，区分存在、不存在及无法证明 |
| C4 | 对照签名 Query、签名不匹配、认证数据不一致 | 拒绝不匹配结果，明确区分节点签名与认证状态证明 |
| X1 | 固定输入、时间与测试身份，对比三 SDK 的 Principal 和请求 ID | 规范要求唯一的字节完全相同，非确定性签名以交叉验签为准 |
| X2 | Ruby 编码交给参考端，参考端编码交给 Ruby | Candid 类型和值等价，记录字段顺序等可接受差异 |
| X3 | 同一批认证样本与旧 API 样本分别回放 | 结论一致，支持范围和分母预先冻结，不能删除失败向量 |
| R1 | 构建候选 gem 并计算 SHA-256，在空 GEM_HOME 从仓库外安装 | 加载版本、包内文件、入口和依赖正确，无开发凭据或测试私料 |
| R2 | 用旧版示例逐一迁移到候选版，在本地服务重跑 | 参数、返回、异常和弃用行为与迁移表一致 |
| R3 | 在隔离消费项目恢复上一已验证包及其锁文件和运行时 | 离线冒烟通过，未决请求按 ID 对账，不重放写入。无可信旧包时暂停发布 |

## 记录与判定

每个 PR 复制以下模板到对应任务，链接可复查的脱敏日志与样本摘要。

```text
任务 / 子议题 / PR / SHA / 验收日期
执行人 / 复核人 / 环境与上游版本
命令 / 输入与种子 / 预期 / 实测 / 证据链接
通过数 / 总数 / 跳过及原因 / 覆盖率
兼容差异 / 回退方式 / 阻塞及负责人 / 复测 SHA
结论 PASS | FAIL | BLOCKED
```

仅 PASS 可勾选。FAIL 先补回归用例，修复后重跑失败组及其下游。BLOCKED 保持议题开放。签名、证书、资产接口需独立复核。八组全部通过后维护者记录 Go 或 No-Go，任何缺证或未解决回归均为 No-Go。发布、部署、打标签另行授权。

## 1.9.0 development

Track [Epic 118](https://github.com/tuminfei/ic_agent/issues/118) against the
[ordered plan](docs/roadmap-1.9.md) and [local evidence](docs/v1.9-evidence.md).
Review all seven certified DID digests, 18 ledger/index pairs and 12 contract
mappings. Require mismatched network, incorrect ledger and cursor regressions.
Run the installed offline and PocketIC examples, including recovery in a
separate process. Keep simulation, mainnet reads and asset writes separate.
Keep #86, #97 and #109 open until each original gate has independent evidence.

## 1.10.0 development

Follow [Epic 133](https://github.com/tuminfei/ic_agent/issues/133), the
[ordered gates](docs/roadmap-1.10.md) and [evidence](docs/v1.10-evidence.md).
Require a signed tip and two separate archive canisters, anonymous reads,
incorrect-root and stale-proof failures, an authenticated lost-response
record and a status-only second process. Compare 22 offline and 13 loopback
examples against the installed gem. Run the optional Active Job adapter
separately. Keep #97, #86 and #109 open until their individual gates pass.

## 1.11.0 development

See [the per-issue gates](docs/roadmap-1.11.md). Run the offline guard before
the SDK. Reproduce both portable vector generators and the HTTP V2 witness.
Run both offline seeds, the two isolated PocketIC rounds, official ledger and
archive validation, and 37 offline plus 13 loopback examples. Exercise Rails
in a separate consumer install. Record candidate and baseline separately on
native Linux and macOS with the same dependency pins. Retain all failed runs.
Require independent signing, verification, asset and async-write review before
release. No production writes, automatic replay, or implicit trust changes.
