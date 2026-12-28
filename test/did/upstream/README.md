# ICP-043 · 官方与公开项目 DID 验收

[Epic #47](https://github.com/tuminfei/ic_agent/issues/47) · [子项 #54](https://github.com/tuminfei/ic_agent/issues/54) · [实施方案](../../../docs/did-epic.md) · [固定清单](manifest.json)

2026-12-28，Codex 本地执行，SDK 基线 d6b38b133997d8e5504b12e97b998cec301d184d。**52/52 项符合预期，490 个顶层方法的签名与 Rust 一致**。35 份服务可以直接构造 Actor（430 个方法）。其余包括 2 份无服务的类型文档、9 份官方反例与 6 份依赖 import 的服务（60 个方法）。后者由外部工具展开后验证。未访问线上 canister，不能据此推断在链版本、调用结果或二进制编解码等价。

| 来源及固定版本 | 直读服务 | 类型文档 | 反例 | 依赖导入 | 方法 |
| --- | ---: | ---: | ---: | ---: | ---: |
| [DFINITY Candid 测试](https://github.com/dfinity/candid/tree/b1b24471614cd7bd0923281b9b45d8c8874aee5b/rust/candid_parser/tests/assets) | 19 | 2 | 9 | 1 | 96 |
| [IC 系统接口](https://github.com/dfinity/ic/tree/d068ce09863ba096a10d2adde01d6205cb68e13d/rs) | 5 | 0 | 0 | 0 | 173 |
| [Internet Identity](https://github.com/dfinity/internet-identity/tree/72c9bf04a7210f9a5d4c94098a86d28d735ac8e1/src) | 2 | 0 | 0 | 0 | 146 |
| [OpenChat 后端](https://github.com/open-chat-labs/open-chat/tree/fa39eb64c59d600802b38a63f9935f6576a2383b/backend/canisters) | 9 | 0 | 0 | 5 | 75 |

选取 Candid tests/assets 下的独立输入与 codegen 示例，排除 ok 目录的生成结果和专门的 import 测试。系统接口覆盖 ICP、ICRC-1、NNS、SNS 和 Registry。Internet Identity 包含主接口与归档，OpenChat 取 backend/canisters 下 14 份 DID。清单另列 4 个仅用于解析导入的依赖，未重复计分。清单 SHA-256 为 `e2d25be9172f1cff0b9245cdee87c0add95d900d0f3a8329319c16ccfe3272cd`。

## 判定方法

- 来源文件按仓库、提交和路径取原始字节。先校验全部 56 个 SHA-256，再运行独立的 didc 0.5.3 与 candid_parser 0.4.0（candid 0.10.34）。[Rust 参照程序](src/main.rs) 通过 check_file 获取类型环境，先编号再遍历子节点，避免循环展开。图与展开文件均按初次 Rust 输出固定摘要，Ruby 不生成期望值。
- Ruby 从显式 DID 解析，核对声明数量、来源及原文摘要。从 Actor 的内部方法表取出实参类型、结果类型和模式，与 Rust 按方法名逐个比较。参数和返回位置严格有序，递归比较 opt、vec、record、variant、func、service 和字段 ID。已访问的引用对只检查一次。只对服务可达签名做类型图比较，不比较构造参数或未使用声明的完整结构。
- comment、recursive 两例检查类型声明数、服务缺失及 Actor 拒绝。bad_comment、collision_fields、collision_fields2、invalid_cyclic、not_func、not_serv、oneway、surrogate、undefine 九例要求 Rust 拒绝，Ruby 报词法、语法或语义错误。
- example 及 OpenChat 的 group_index、storage_bucket、storage_index、translations、user_index 六例先验证 SDK 明确拒绝 import，再用 didc bind -t did 的输出重跑。只在准备阶段解析固定的本地依赖。SDK 本身仍不读取导入路径。
- 首轮 51/52，official-example 合并导入的方法顺序与 Ruby 不同。按 [Candid 服务语义](https://github.com/dfinity/candid/blob/b1b24471614cd7bd0923281b9b45d8c8874aee5b/spec/Candid.md) 修正比较器，按名称匹配，不修改 SDK 或原始样本。[负向测试](../../../spec/ic_agent/did_reference_spec.rb) 验证参数换位、模式变化、字段 ID 变化、递归目标变化和缺失方法都会失败。另在临时副本给 actor.did 追加一个空格，摘要检查按预期拒绝。

## 复现

从仓库根目录运行。准备环境需要 Ruby、curl、Cargo、didc 0.5.3 和 Docker。使用空临时目录，外部输入和 Rust 构建产物不进入 SDK 或 Git。联网准备阶段只下载清单和依赖，默认 RSpec 不触发下载。

```sh
work=$(mktemp -d)
suite=test/did/upstream
ruby "$suite/prepare.rb" "$work/data" fetch
cargo build --locked --manifest-path "$suite/Cargo.toml" --target-dir "$work/target"
docker build --target development -t ic-agent-did-dev .
```

随后将参考端断网，以下命令在同一 shell 中执行。macOS 本轮使用 sandbox-exec 禁止参考程序联网，Docker 回放使用只读语料挂载。

```sh
ruby "$suite/prepare.rb" "$work/data" reference "$work/target/debug/did-reference"
docker run --rm --network none -v "$work/data:/corpus:ro" ic-agent-did-dev sh -ec '
  BUNDLE_FROZEN=true bundle check
  ruby test/offline_test.rb
  bundle exec rspec --seed 17 spec/ic_agent/did_reference_spec.rb
  bundle exec ruby test/did/upstream/replay.rb /corpus
  bundle exec rake -T
  bundle exec rake verify
  bundle exec rake test:coverage
'
```

若上游变更，单独审阅提交、依赖、许可及参照输出变化。不要用 Ruby 输出覆盖固定摘要。任何缺失、摘要不符或签名不符均应中断验收。无网络时可直接重用已验证的 data 目录运行回放。撤回本次测试只需撤回 ICP-043 的测试与文档提交，保留 SDK 的离线保护。

## 执行记录

- 参考端 macOS ARM64，Cargo 1.93.0，Ruby 4.0.7。验证 56 份源文件和 52 个 Rust 结果。下载使用固定原始 URL，另验证缺件重取和缓存校验。
- SDK 端 Linux ARM64，Ruby 4.1.0，Bundler 4.1.4。使用已有依赖镜像，在新目录复制当前源码，断网自检 5/5。比较器 2/2，外部语料 cases=52、failed=0、methods=490、network_attempts=0。
- rake verify 聚焦 11/11，种子 17、91 各 169/169，零失败、跳过、出站。两轮 ID 摘要均为 `cebb0a43ef8d124c14a1ea7752d602c3dcad9e5fa6d9ea5b4bc72b53106be466`。整体行覆盖率 97.10%，核心 96.41%。RuboCop 1.80.2 Lint 基线 11、当前 11、新增 0。
- 结果仅代表本地验收。独立评审和远端平台 CI 尚未执行。未推送、发布或写入主网。
