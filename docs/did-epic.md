# Epic #47 · Candid DID 解析器实施与验证

[GitHub 父项](https://github.com/tuminfei/ic_agent/issues/47) · [ADR-0001](decisions/0001-candid-did-parser.md) · [迁移说明](migration.md#did-text-and-schema-inspection) · [原验收标准](../ACCEPTANCE.md)

基线为 dd28cf087c1efea7397a51130662c0afdeca8fb8，旧 SDK 行为继续按 4f29e81 追溯。承接 #22，不修改 #37 的版本计划。当前只涉及 DID 文本、方法表和字段 ID 传递。签名、网络重试、资产操作、导入文件加载、发版均不在范围内。每项依赖上一项。实现者提供复现步骤，维护者复核差异与回退，独立评审和当前提交 CI 完成之前保持开放。

2026-12-28 补充 [ICP-043 官方与公开项目验收报告](../test/did/upstream/README.md)。下文 ICP-042 的 167 例是上一轮记录，新增比较器测试后为 169 例。外部样本单独断网回放。

## 实施顺序

| 任务 | 改动及交付边界 | 进入下一阶段的检查 |
| --- | --- | --- |
| [ICP-037 · #48](https://github.com/tuminfei/ic_agent/issues/48) | 从旧 Parser 和 Writer 捕获树形、字符串、方法元数据。固定语料和跨 SDK 环境 | 旧实现能回放原始投影。四个缺口应在旧实现上失败，禁止按新结果改写样本 |
| [ICP-038 · #49](https://github.com/tuminfei/ic_agent/issues/49) | Lexer 产生带字节范围的 token，Syntax 递归构建只读节点。先有序保留所有字段，再判断重复 | 覆盖 UTF-8、嵌套块注释、转义、空白、函数、服务构造器、尾分隔符和 EOF。错误定位到行、字符列和字节位置 |
| [ICP-039 · #50](https://github.com/tuminfei/ic_agent/issues/50) | Resolver 校验声明、别名、方法及编号。Compiler 按文档缓存具体类型和递归占位。编解码按字段真实 ID 匹配 | 拒绝裸别名环、未定义引用、无效方法、重复 ID、歧义和超限。互递归两个入口、共享类型、文本与数字同名均做字节往返 |
| [ICP-040 · #51](https://github.com/tuminfei/ic_agent/issues/51) | Actor 仅在完整编译后绑定实例方法。Parser 和 Nodes 提供旧查询和 Writer 投影 | 四来源调用的参数字节、返回类型、路由相同。非法显式 DID 零回退。异签名交替与并行各 100 次。重放 Governance、NFT 及 #45 的旧构造器断言 |
| [ICP-041 · #52](https://github.com/tuminfei/ic_agent/issues/52) | 移除六份语法和旧构树代码。同步 require、gemspec、锁文件、manifest、安装检查与迁移说明 | 冻结检查成功。无 Git 构建，核对清单、RBS、SHA-256。独立 GEM_HOME 在仓库外加载 gem 并构造 Actor，旧依赖未加载 |
| [ICP-042 · #53](https://github.com/tuminfei/ic_agent/issues/53) | 对照 Rust、Go、JS 和旧版。检查吞吐、分配量、回归、覆盖率、Lint 和 #45 | 两个种子的非空 ID 集合一致，无失败、跳过、出站。整体覆盖率 ≥90%，核心 ≥95%，无新增 Lint。平台 CI 和独立评审单独记录 |
| [ICP-043 · #54](https://github.com/tuminfei/ic_agent/issues/54) | 固定 52 份上游入口与 4 份依赖。Rust 生成参照，Ruby 断网比较 | 35 份直读服务、2 份类型文档、9 份反例、6 份离线展开服务均符合预期。490 个方法签名匹配。保留导入限制与比较器负向检查 |

实现将类型环境放在 Resolver 与 Compiler 的实例变量中，AST 节点由 Syntax::Node 表示。保留的 Nodes 仅为适配器。编码器继续使用原有 Candid 类型。旧数值键与文本冲突时的映射见迁移说明。性能对比仅记录同环境实测值，未设提速倍数门槛。

## 验证步骤

### 语料与对照

[13 个合成输入](../test/did/cases.json) 按 [Candid 规范 b1b2447](https://github.com/dfinity/candid/blob/b1b24471614cd7bd0923281b9b45d8c8874aee5b/spec/Candid.md) 手写。文件 SHA-256 为 `00172be1858b72af75f4f0ddab83701005fb48fb5065944aa5cbce7233112b02`。名称以 reject_ 开头的四例预期被拒绝。其余九例预期编译成功。旧版只冻结既有成功契约，single_line、compact、callback、quoted 为已知失败。两类输入不能互换。

先在联网的准备环境安装 didc 0.5.3，按锁文件准备 JS 和 Go。Go 使用 [agent-go v0.10.0-alpha](https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/candid/did/idltype.go)。Go 只用于比较，不能替代语义验收。

```sh
npm ci --ignore-scripts --prefix test/interop/js
(cd test/did && go build -mod=readonly -o /tmp/ic-agent-did-go reference.go)
docker build --target development -t ic-agent-did-dev .
docker build --target consumer -t ic-agent-did-consumer .
```

断网后运行。Go 二进制必须与回放系统的 OS 和 CPU 一致。Rust CLI 仅接收固定的无 import 样本。JS 使用独立的数字标签和固定值，与 Ruby 对应的十六进制断言双向核对。

```sh
ruby test/did/reference.rb
/tmp/ic-agent-did-go < test/did/cases.json
node test/interop/js/did.mjs 4449444c016c02077de78ca1027101002a026f6b
docker run --rm --network none ic-agent-did-dev sh -ec '
  ruby -v
  bundle -v
  BUNDLE_FROZEN=true bundle check
  bundle exec rake -T
  ruby test/offline_test.rb
  bundle exec rspec --seed 17 spec/ic_agent/did_spec.rb spec/compatibility/did_spec.rb spec/ic_agent/actor_spec.rb spec/ic_agent/canister_spec.rb spec/ic_agent/nft_canister_spec.rb
  bundle exec rake verify
  bundle exec rake test:unit test:compatibility test:conformance
  bundle exec ruby test/types/inventory.rb
  bundle exec rake test:coverage
  bundle exec ruby test/did/bench.rb
  bundle exec rake build
  ruby test/package_check.rb pkg/*.gem
  sha256sum pkg/*.gem
'
docker run --rm --network none ic-agent-did-consumer
```

使用同一运行环境将 bench.rb 放入 dd28cf0 的临时副本，分别运行脚本。每组先测首次构造，再运行五次，取耗时中位数和平均分配量。首次构造不包含 require。Lint 在另装 RuboCop 1.80.2 的断网环境运行 `ruby test/lint_delta.rb /path/to/dd28cf0`。覆盖率脚本包括未加载文件，核心目录集合沿用原定义。

## 回退与复核

有未解释的调用路由、字段 ID、返回类型、错误回退或兼容差异即停止切换。维护者按清理、调用接入、编译器、语法器的逆序回退对应提交，恢复与代码配套的锁文件和清单。保留失败语料与断网保护，恢复旧版本后重跑原有兼容组。禁止运行时尝试另一套解析器或隐式改用远端 DID。已提交且结果未知的请求只能按原 ID 对账。合并、标记版本与发布分别授权。

## 本地验收记录 · 2026-12-28

执行者 Codex。集成代码为 `2a8a6f7ca0a8ef035f3835762344d41c0b469b96`。实施提交依次为 ICP-037 fc0427f、038 44b6734、039 af6f7e1、040 364e4ab、041 2a8a6f7。ICP-042 在此记录结果，未获得独立评审。

### 断网回放

Linux ARM64，Ruby 4.1.0，Bundler 4.1.4，依赖镜像 `sha256:a2b50b0b4d779e5fb0895c9832030118773700e0ebe1a9e10dd5c7ed5be4c8fe`。使用 Docker --network none，将当前源码复制到独立目录运行上面的检查，另用 git archive 2a8a6f7 重跑 verify、覆盖率与构建。依赖镜像包含旧 gem，冻结依赖和独立消费端分别验证。

| 检查 | 本地实测 |
| --- | --- |
| bundle check、离线自检 | 通过，5 条受控出站全部被拦截 |
| DID、旧 Writer、Actor、Governance、NFT 定向组 | 35/35 |
| rake verify | 聚焦组 11/11。种子 17、91 各 167/167，无失败、跳过或出站。ID 集合 SHA-256 均为 `770fed121d66122107b446a47f900a3eb1bc36e17ccefba0fd2934682cd6160d` |
| unit、compatibility、conformance | 157/157、10/10，固定向量、Governance、归档和安装检查通过 |
| 覆盖率 | 整体 2682/2763（97.07%），核心 1610/1671（96.35%） |
| RBS 清单、Lint | 223 个方法、45 个常量均有声明。RuboCop 1.80.2 Lint 从 22 降到 11，新增 0 |
| #45 叠加试验 | 在 b9a0410 临时副本叠加 AST、Canister、字段 ID 代码及用例，沿用该分支锁文件和旧资源。首次 3 处旧接口缺口和后续 NFT 裸 principal 标签冲突已修复。定向 10/10，两轮各 187/187，ID 摘要 `c1154431ac4dd42e24088710628dbf6bc3b0e7a6e460ccda9513d6ac3c06cb00`。该结果不覆盖实际合并后的依赖和打包 |
| macOS ARM64 | Ruby 3.4.8、4.0.7 以 sandbox-exec 禁网，单独加载 canister 和锁定的纯 Ruby 依赖。各 13/13，字段向量一致，未在这两版运行完整 SDK 套件 |

### 参考端和包

- Rust didc 0.5.3 的 check 接受 9 例，拒绝 4 例。使用本机 CLI，未将其认作 ADR 固定源码的构建。
- Go 1.26.12、agent-go v0.10.0-alpha 在 Linux ARM64 容器内执行。ParseDID 拒绝尾随输入，其余 12 例可转换为服务对象。纯别名环、重复 ID、非函数方法引用未被该转换入口拒绝。只记录语法与转换状态，不据此推断签名等价。Ruby 按规范拒绝这三例。
- JS @icp-sdk/core 6.1.5 与 Ruby 对数字 7、文本 "_7_" 组成的 record 均编码为 `4449444c016c02077de78ca1027101002a026f6b`，JS 回读和 Ruby 断言通过。
- 首次无 Git 源码副本构建 SHA-256 为 `1ba225e4ebc22397d077d2313ccaa30e6f904197bf8874090d5874b906668763`。git archive 2a8a6f7 两次构建均为 `557823ca2ffed32d562427485677682e845794388e0cba3c4d6221b0427cf402`。52 个文件逐文件内容和 gem 元数据相同，tar 内文件权限有 0644 与 0664 的差别。旧语法文件为零，RBS 保留。使用新 GEM_HOME 预装运行时依赖后断网，仓库外 gem install --local 并运行 ruby install_check.rb --installed，另重装归档包复验通过。版本仍为 1.0.0，仅用于测试。

### 构造开销

同一 Ruby 4.1 Linux ARM64 镜像，分别复制 dd28cf0 和新源码到容器内部目录。每列记录首次构造 / 五次中位数（毫秒）和每次平均分配对象数。无网络请求。共享主机有并发负载，绝对耗时和倍数不作为发布保证。

| 输入 | dd28cf0 毫秒 | 新版毫秒 | dd28cf0 对象数 | 新版对象数 |
| --- | ---: | ---: | ---: | ---: |
| 单个查询 | 0.320 / 0.163 | 0.207 / 0.035 | 752 | 148 |
| Governance | 28952.686 / 30901.498 | 5.482 / 5.245 | 49084016 | 15108 |
| 25 个方法共享别名 | 7905.623 / 7625.744 | 0.808 / 0.720 | 18301052 | 2367 |
| 16 层 opt | 44.918 / 35.908 | 0.300 / 0.103 | 127469 | 290 |

### 待复核

维护者需复核字段键映射、限制阈值、旧内部接口迁移及 #45 集成顺序。在获准推送后以 PR 最新提交运行平台矩阵、完整 Steep 和 PocketIC。当前未推送，未触发远端 CI，未做独立评审，未执行 PocketIC 或主网写入。以上证据仅支持本地实现验收，父项与子项保持开放。
