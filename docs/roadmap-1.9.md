# ic_agent v1.9.0 提案

基线 [v1.8.0 / 30ffcee](https://github.com/tuminfei/ic_agent/releases/tag/v1.8.0)。2026-12-29 UTC 调研。[Epic #118](https://github.com/tuminfei/ic_agent/issues/118) 已立项。以下为设计与验收目标。优先让 Ruby 应用查到正确的资产、账户历史和跨链状态，写操作按资产独立验收。

## 公共 canister 实测

[主网目录快照](protocol/public-canisters-1.9.json)列出 18 组 Ledger、Index，另含 4 个 Minter、12 个以太坊合约、Ledger Suite Orchestrator 以及首批 6 组 DID 和补充的 ICP Index DID 摘要。快照供复核，禁止作为自动付款配置。未采集账户余额、签名或交易数据。

1. 从 [官方 Chain-key ID 表](https://docs.internetcomputer.org/references/chain-key-canister-ids/)、[系统目录](https://docs.internetcomputer.org/references/system-canisters/)、[ckETH 部署配置](https://github.com/dfinity/ic/blob/b816280c7b47cad3dd0ae45cd97a1bf9006e1ef9/rs/ethereum/cketh/mainnet/canister_ids.json)及 [ckSOL 部署表](https://github.com/dfinity/cksol/blob/183523657af3c934e2c9ab7163fe110dc7a8f923/README.md)取得候选 ID。使用本地 v1.8.0、CRuby 4.0.10、Bundler 4.1.4、匿名 Agent、默认主网根和查询验签，通过 https://icp-api.io 只读核对。联网调研独立于禁网测试。
2. 用最小查询 DID 读取 ckETH Minter 的 `get_minter_info`，取 `supported_ckerc20_tokens`。逐个用 `canister_ids({chain_id: 1, address: ...})` 查编排器，12/12 Ledger 与 Minter 一致。再对全部 18 组分别查 Ledger 的 `icrc1_symbol` 和 Index 的 `ledger_id`，18/18 匹配。查询验签不能替代 ICRC-3 交易证明。
3. [Dashboard 数据](https://icrc-api.internetcomputer.org/api/v1/ledgers?limit=100)当次返回 63 条，12 种 ckERC20 的合约及 Ledger 匹配。官方静态表当时少列 ckBAT。Dashboard 当次未列 ckSOL，已通过 DFINITY 部署表及主网 Ledger、Index 交叉核对。禁止按名称前缀认定官方资产。
4. 用 `IcAgent::SystemState.canister_metadata(agent, id, 'candid:service')` 单独读取 6 份认证元数据，核对原始字节。ckBTC、ckETH、ckSOL Minter 及编排器与快照中固定的源码一致。ckDOGE Minter 和 ckUSDT Index 有版本差异，例如上游 Index 多出 authorized_mint 和 authorized_burn。发布前重新复核，不自动导入新接口。
5. Rust candid_parser 0.4.4 解析和类型检查 6/6 通过。禁网执行 `IcAgent::Actor.new(nil, 'aaaaa-aa', did)` 通过 5/6。ckUSDT Index 在第 170 行 service 前报 expected ;。最后一个 type 声明以右花括号结束。[Ruby 解析器](../lib/ic_agent/ast/syntax.rb)当前要求分号。最小回归输入为 `type T = record { n : nat } service : { get : () -> (T) query }`。仅允许合法末尾省略，两个声明之间缺分隔符仍报错。显式 DID 无效时禁止联网替换。

## 模块及交付顺序

| 顺序 | 提案 | 实施范围与验收 |
|---|---|---|
| 1 | P0 ICP-087 [#119](https://github.com/tuminfei/ic_agent/issues/119) 上游与测量 | 固定 Rust ic-agent / ic-utils 0.51.0、Python icp-py-core 2.3.1、IC 0.72.0 和 DID 摘要。新增 Linux 原生性能工作流，独立归档原始样本、环境和提交。 |
| 2 | P0 [#97](https://github.com/tuminfei/ic_agent/issues/97) | macOS、Linux 各三轮换序，默认与池化分别独立 ≥1,000 条、交替 ≥2,000 条。逐组 p95 回退 ≤5%，1 MiB 准备中位耗时降低 ≥50%。追踪 p99，保留超线数据。 |
| 3 | P0 ICP-095 [#120](https://github.com/tuminfei/ic_agent/issues/120) 公共目录和 DID | 先修复上述兼容问题，按下文七类组织目录，隔离网络、角色和调用模式，验收 18 组映射、12 个合约、6 份接口和负例。 |
| 4 | P0 ICP-088 [#121](https://github.com/tuminfei/ic_agent/issues/121) 更新回执 | Actor 和生成客户端提供 submit_update、resume_update、wait_async。丢响应、并发等待、取消及重启后均按原 ID 对账，断言只发一次。 |
| 5 | P1 ICP-089 [#122](https://github.com/tuminfei/ic_agent/issues/122) 类型化批量读取 | 复用 QueryPool，限制并发与队列，按输入索引返回结果和局部错误，拒绝更新方法。 |
| 6 | P0 ICP-096 [#123](https://github.com/tuminfei/ic_agent/issues/123) 资产与历史 | 复用 Standards::Ledger 和 CyclesLedger，增加 Index 分页、同步高度及可选子账户查询。覆盖 ckBTC、ckETH、ckUSDT、ckUSDC、ckDOGE、ckSOL、其余 ckERC20、ICP 和 TCYCLES。 |
| 7 | P0 ICP-097 [#124](https://github.com/tuminfei/ic_agent/issues/124) 跨链只读与操作预览 | 实现下表查询、费用组成、状态映射及预览。显式列出每步 query、update、链外签名或代理要求。预览不触发任何写入。 |
| 8 | P0 [#86](https://github.com/tuminfei/ic_agent/issues/86) | 有新假设才回放。并发 4 两种传输每千条状态读取 ≤500 次才进入实测，HTTP/条 ≤1.5、p95 降低 ≥15%、串行回退 ≤5%。禁止跨批缓存和共享验签结论。 |
| 9 | P1 ICP-090 [#125](https://github.com/tuminfei/ic_agent/issues/125) 认证区块 | 以 ICRC-3 认证链头反向验证连续区块及归档。验证根、时间、见证和父哈希。Index 结果单独标记，缺证明不得标为已验证。 |
| 10 | P1 ICP-098 [#126](https://github.com/tuminfei/ic_agent/issues/126) 显式跨链写入 | 首批仅评估 ckBTC 和 ckETH 家族。按下述验收门槛逐项开放。未达标只交付查询、预览和模拟。 |
| 11 | P1 ICP-091 [#127](https://github.com/tuminfei/ic_agent/issues/127) / ICP-099 [#128](https://github.com/tuminfei/ic_agent/issues/128) 协议与公共服务 | Sender Info 互操作向量、子网指标、Threshold P-256 类型。按 rpc、system、governance、oracle、ai 分组提供能力表和示例。 |
| 12 | P1 ICP-092 [#129](https://github.com/tuminfei/ic_agent/issues/129) / ICP-093 [#130](https://github.com/tuminfei/ic_agent/issues/130) | 保留 AI 模拟、Rails 后台恢复案例。测量线程复用、空参数编码、大 Blob 峰值 RSS、分配和 GC。 |
| 13 | P1 [#109](https://github.com/tuminfei/ic_agent/issues/109) | 保留 5 ms TLS、每档 ≥64 波，补高延迟和连接受限场景。并发 8、16 相对预热池吞吐均提升 ≥15%、p95 回退 ≤5% 才考虑可选传输。 |
| 14 | P0 ICP-094 [#131](https://github.com/tuminfei/ic_agent/issues/131) 发布 | RBS、英文指南、迁移、示例、打包、跨平台 CI 及独立复核。三个遗留任务分别按原门槛判定。 |

## PublicCanisters 分类

按调用者要完成的任务分成七类。每个 canister 角色只在一处定义，跨类通过引用关联。官方文档的系统、协议与应用分类单独记录为来源。拟议文件布局如下。

```text
lib/ic_agent/public_canisters/
├── registry/                 # 内部网络配置、ID 解析和能力校验
├── assets/                   # IC 内余额、转账、授权、历史
│   ├── catalog.rb
│   ├── ledger.rb
│   └── index.rb
├── bridges/                  # 跨链充值、赎回、费用和恢复
│   ├── bitcoin/              # ckBTC
│   ├── ethereum/             # ckETH、ckERC20、编排器
│   ├── dogecoin/             # ckDOGE
│   ├── solana/               # ckSOL
│   └── withdrawal.rb
├── rpc/                      # Bitcoin、EVM RPC、SOL RPC
├── system/                   # CMC、NNS Registry、Internet Identity
├── governance/               # NNS Governance、SNS-W
├── oracle/                   # XRC
└── ai/                       # LLM 应用代理
```

- `registry/` 供七类共用，每份快照只描述一个 IC 网络。加载 gem 和本地目录查找均不联网。
- `categories.assets` 细分为 `native`（ICP、TCYCLES）、`chain_key`（ckBTC、ckETH、ckDOGE、ckSOL）和 `ckerc20`（12 种）。三组共用 Ledger 和 Index 适配器。TCYCLES 账本与 CMC 的 ICP 兑换职责分开。
- 资产条目的 `bridge` 引用 `categories.bridges` 内的源链键。ckETH 与 12 种 ckERC20 共用一个 Ethereum Minter。ckWBTC 对应以太坊合约，不能路由到 Bitcoin Minter。IC 内转账不调用 Minter。原生链 RPC 独立于跨链兑换。
- 其余五类记录来源和证据级别。每个方法另需标记 query、update、应用代理或仅目录展示。目录收录不授予写权限。
- ICP-095 验收包括核对 18 组 Ledger 与 Index、合约及链 ID，验证全部跨类引用。未知分类或网络明确报错。覆盖 ckUSDT 与 ckETH 共享 Minter、ckWBTC 与 ckBTC 分流、同名测试资产隔离。

## 公共资产 API

保留原 Actor 与 Standards 接口。以下分类入口已在本地候选版实现。范围与未通过项见[验收记录](v1.9-evidence.md)。

```ruby
catalog = IcAgent::PublicCanisters.new(agent, network: :ic)
asset = catalog.assets.fetch("ckUSDT", chain_id: 1)
balance = asset.ledger.balance_of(account)
page = asset.index.transactions(account, limit: 20)
bridge = catalog.bridges.for_asset(asset)
plan = bridge.preview_withdrawal(amount: amount_in_base_units, recipient: address)
```

- 目录键使用 IC 网络、源链网络、合约和 Ledger。符号仅作受控别名。Bitcoin Testnet4、Sepolia、Solana Devnet 分开建表。即使部署在 ICP 主网也不能混入主资产。自定义网络显式注入目录和可信根。动态发现新资产须经复核才可写入。
- 查询 `icrc1_fee`、`icrc1_decimals` 和支持的标准，使用整数最小单位。校验 32 字节子账户，ICP 旧 AccountIdentifier 和 ICRC Account 分开适配。Index 的 start 为排他游标，限制页数及总量，检测重复、无进展、未同步和错误 Ledger。历史显示与最终入账证明分开。
- 费用、最小金额、确认数、Helper 合约和授权额度在执行前重新查询。有变更即重新确认。每个步骤记录调用人、目标、方法、原请求 ID、账本区块号及外链交易标识的对应关系，不记录密钥或签名信封。

| 资产 | 可先交付的查询 | 带副作用或另需能力的调用 |
|---|---|---|
| ckBTC | get_minter_info、get_known_utxos、get_deposit_fee、estimate_withdrawal_fee、retrieve_btc_status_v2 | get_btc_address、update_balance、retrieve_btc_with_approval 均为 update。确认不足、隔离、退款及处理中分别建模。 |
| ckETH / ckERC20 | get_minter_info、eip_1559_transaction_price、withdrawal_status 和编排器 canister_ids | deposit_eth、deposit_erc20 注册地址是 update。区分地址有效期和 Helper 模式。外链钱包独立签署。withdraw_eth 和 withdraw_erc20 分开，后者核对代币及 ckETH 两条额度、余额、手续费和销毁记录。 |
| ckDOGE | get_minter_info、get_known_utxos、estimate_withdrawal_fee、retrieve_doge_status | 独立 DID，费用返回 variant。取地址、更新余额、提现仅做模拟。 |
| ckSOL | get_minter_info、deposit_sol_status | get_deposit_address、withdraw_sol_status 为 update。deposit_sol 涉及 cycles，不能作为直接 ingress 示例。首期仅查询和代理演示。 |

## 其他公共服务

参考 [系统目录](https://docs.internetcomputer.org/references/system-canisters/)、[协议目录](https://docs.internetcomputer.org/references/protocol-canisters/)和[应用目录](https://docs.internetcomputer.org/references/application-canisters/)。以下为文档候选，未逐项实测。按方法标记可直接查询、需身份更新、需应用 canister 代理或仅目录展示。

| 分类 / 服务 | 主网 ID | v1.9.0 取舍 |
|---|---|---|
| system / CMC | rkp4c-7iaaa-aaaaa-aaaca-cai | ICP/XDR 汇率与证明验证示例，充值和通知另立写入流程。 |
| system / NNS Registry、Internet Identity | rwlgt-iiaaa-aaaaa-aaaaa-cai / rdmx6-jaaaa-aaaaa-aaadq-cai | 首期仅登记，不开放身份或网络配置操作。 |
| governance / NNS Governance、SNS-W | rrkah-fqaaa-aaaaa-aaaaq-cai / qaa6y-5yaaa-aaaaa-aaafa-cai | 治理只读、SNS 发现，发现结果不自动加入官方资产列表。 |
| rpc / Bitcoin | ghsi2-tqaaa-aaaan-aaaca-cai | 区分底层 UTXO 与 ckBTC 余额。付费方法通过应用 canister。 |
| rpc / EVM RPC、SOL RPC | 7hfb6-caaaa-aaaar-qadga-cai / tghme-zyaaa-aaaar-qarca-cai | 代理示例覆盖成本、提供方不一致、超时和限额。RPC 支持某链不代表该链能向 ckETH Minter 充值。 |
| oracle / XRC | uf6dk-hyaaa-aaaaq-qaaaq-cai | get_exchange_rate 需附带 cycles，展示代理调用、精度和报价时间。 |
| ai / LLM | w36hm-eqaaa-aaaal-qr76a-cai | 延续自有应用 canister 与模拟案例。 |

SOL RPC 单独核对。协议目录当时的 SOL RPC 字符串未通过 Principal 校验，表中采用 [DFINITY 生产配置](https://github.com/dfinity/sol-rpc-canister/blob/18d6808566b43558dc9a5bb434d2b8a649be32e1/canister/prod/canister_ids.json)。其主网认证 DID 与[同版源码](https://github.com/dfinity/sol-rpc-canister/blob/18d6808566b43558dc9a5bb434d2b8a649be32e1/canister/sol_rpc_canister.did)的 SHA-256 均为 `8680a9d04b539be897b1fb628110db4827c2d8fb9b1747336a20a105d5624fe6`。未调用付费 RPC。

## 验收与回退

- 从 17 个示例增至至少 25 个，新增资产发现、ckUSDT 余额、账户历史、ckBTC 手续费、ckERC20 提现预览、ckSOL 状态、RPC 代理模拟、跨进程对账。CI 全部使用固定夹具或本地回环。主网只读探测须单独显式启用。
- 区分 IC 内转账与外链赎回。预览不自动 approve。分步显式授权，限制额度和有效期，检查 expected_allowance。验证交易前后余额、手续费、额度和重复结果。覆盖错误网络、错合约、错收款人、授权成功但后续失败、单边销毁、退款、断线、取消及重启。每个未决步骤先按原 ID 对账，禁止自动重试写入。IC 接受请求、账本扣款、外链发送与外链最终确认分别报告。
- 两轮 PocketIC 验证 IC 状态机与代理边界。模拟不算真实跨链验证。真实写入需另行授权、使用隔离测试资产，并通过签名、认证及资产独立复核。缺少对应环境就保持该写入口关闭。回退时停发、保留恢复记录和兼容读取进程。
- Ruby 3.4 / 4.0 / 4.1 在 Linux x86_64、ARM64 和 macOS ARM64 验收。禁网双种子 17/91、独立安装、互操作、RBS 与打包清单一并验证。调研没有发起主网更新、充值、授权或提现。
