# ADR-0001 — 用 StringScanner 和递归下降解析 Candid 接口

- 提议中 · 2026-12-28 · Codex · 待维护者评审
- [ICP-017 / #22](https://github.com/tuminfei/ic_agent/issues/22) 后续设计，涉及 ICP-015、016、018。[Epic #47](https://github.com/tuminfei/ic_agent/issues/47) · [实施与验证](../did-epic.md) · 暂无实现 PR，不替代已接受的决策。
- 本次观察版本为 dd28cf087c1efea7397a51130662c0afdeca8fb8。旧 API 兼容基线仍为 4f29e81。

## 背景与决策

建议让每份 DID 只经过一次语法解析。语法树保留声明、名字和位置，类型环境负责校验引用，最后才构造 Ruby Candid 类型。Actor 只接收完整的方法表。这样函数参数里的逗号只属于当前参数列表，方法的参数个数不会受内层语法影响。

当前 [主语法](https://github.com/tuminfei/ic_agent/blob/dd28cf087c1efea7397a51130662c0afdeca8fb8/lib/ic_agent/ast/did_grammar.treetop) 要求 service 左花括号后换行，参数分隔符包含空格。[Canister](https://github.com/tuminfei/ic_agent/blob/dd28cf087c1efea7397a51130662c0afdeca8fb8/lib/ic_agent/canister.rb) 再拆分参数文本，[Assembler](https://github.com/tuminfei/ic_agent/blob/dd28cf087c1efea7397a51130662c0afdeca8fb8/lib/ic_agent/ast/assembler.rb) 用随机名字替换嵌套结构，[StatementParser](https://github.com/tuminfei/ic_agent/blob/dd28cf087c1efea7397a51130662c0afdeca8fb8/lib/ic_agent/ast/statement_parser.rb) 初始化时再次加载语法。仅放宽空白规则无法解决嵌套结构丢失。

### 上游对照

按固定版本的 [Candid 规范](https://github.com/dfinity/candid/blob/b1b24471614cd7bd0923281b9b45d8c8874aee5b/spec/Candid.md) 判断语义。下列结论来自源码阅读，尚未运行跨语言对照。

| 实现 | 观察 | Ruby 取舍 |
| --- | --- | --- |
| DFINITY Rust | [Logos 词法器](https://github.com/dfinity/candid/blob/b1b24471614cd7bd0923281b9b45d8c8874aee5b/rust/candid_parser/src/token.rs)、[LALRPOP 语法](https://github.com/dfinity/candid/blob/b1b24471614cd7bd0923281b9b45d8c8874aee5b/rust/candid_parser/src/grammar.lalrpop#L165-L263) 生成 [IDLProg](https://github.com/dfinity/candid/blob/b1b24471614cd7bd0923281b9b45d8c8874aee5b/rust/candid_parser/src/syntax/mod.rs#L138-L170)。[类型检查](https://github.com/dfinity/candid/blob/b1b24471614cd7bd0923281b9b45d8c8874aee5b/rust/candid_parser/src/typing.rs#L192-L290) 预登记名字，检查纯别名环，再验证定义 | 借鉴阶段划分和检查顺序。Ruby 将编号和排序留到语义阶段，以保留源码顺序用于诊断 |
| Aviate Labs Go 社区版 | [ParseDID](https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/candid/did/did.go) 要求读到 EOF，再将 uPEG 节点转换为 [Description](https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/candid/did/description.go)。[TypeEnv](https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/candid/did/idltype.go) 区分定义、构建中、已完成、递归引用 | 直接构造领域节点，复用其按文档缓存的思路。[文件导入](https://github.com/aviate-labs/agent-go/blob/cbc210abfc24766ef7854632a61d87f1f4e87cfe/candid/did/resolve.go) 与字符串入口分开。Go 转换 service 时会跳过 Func 为空的方法，Ruby 必须解析方法别名或明确报错 |

选择 [StringScanner](https://docs.ruby-lang.org/en/master/StringScanner.html) 处理词法，Ruby 方法表达产生式。保留 Treetop 可减少初期改动，但仍需重写下游字符串处理。Racc 适合需要生成解析表的文法，当前分支可按关键字和一个后续 token 区分。若后续语法出现大量回溯，再评估 Racc。Rust 用作离线参照，避免消费者安装额外工具链。移除依赖前在 Ruby 3.4、4.0、4.1 的独立 gem 环境验证 strscan 加载和打包。

## 内部契约

| 模块 | 输入与输出 | 必须保持的行为 |
| --- | --- | --- |
| lexer.rb | UTF-8 源码 → Token(kind, value, start_byte, end_byte) | 半开字节区间，关键字按完整标识符识别。单独处理字符串转义、行注释、可嵌套块注释。每步消费输入、返回 EOF 或报错 |
| parser.rb、nodes.rb | token 流 → Document(declarations, actor, span) | Data 节点，冻结内部字符串和数组。声明、字段、方法保留有序列表，校验前禁止转 Hash。允许纯类型文档，Actor 入口要求服务 |
| resolver.rb | Document → 已校验的定义索引、引用目标、字段编号、服务签名 | 校验所有定义，包括未使用项。引用保存目标标识，不展开整棵树。每次编译独立维护状态 |
| assembler.rb | 已校验的文档 → 方法名字符串映射到 [参数类型数组, 返回类型数组, 模式] | 复用 Candid::BaseTypes。普通更新在内部使用 nil，构造 func 时传空注解数组。方法表及数组冻结，类型对象仅在绑定完成后发布 |
| canister.rb | 既有四种 DID 来源 → 编译 → 实例方法 | 保留构造参数、来源、原文 SHA-256、invoke、路由和解码。完整校验后再定义方法。保留名通过 invoke 访问 |

### 语法边界

- 顶层解析声明和可选 actor，最后强制 EOF。区分服务构造参数、服务体、服务类型引用。构造参数不进入方法入参。首版识别 import 并返回明确的不支持错误，禁止从远端 DID 隐式读取本地路径或联网。
- 类型节点包括 Primitive、Ref、Opt、Vec、Blob、Record、Variant、Func、Service。Method 的签名可为 Func 或 Ref。解析方法签名和 func 类型共用参数列表逻辑。每层自行消费括号、逗号和可选尾分隔符。
- record 中用后续冒号区分命名字段与无标签类型。variant 的裸标签对应 null，即使同名类型已定义。参数名保留供诊断，不改变位置调用。方法名允许带引号的文本。
- 词法、语法、语义错误统一继承 IcAgent::ValueError。记录阶段、字节区间、从 1 开始的行和字符列。按换行索引延迟换算，覆盖多字节和 CRLF。禁止输出完整 DID。限制输入字节数、token 数、嵌套和引用深度，阈值按真实样本及各 Ruby 版本栈测试确定，超限抛受控异常。

### 类型绑定算法

1. 登记全部声明，拒绝重名和未知引用。沿裸 Ref 链迭代查找最终定义并缓存路径。遇到同一路径的重复名字就拒绝。遇到 opt、record 等构造器即停止追踪裸别名。这样 A = B、B = opt A 可以共享一个目标。
2. 以最终定义为键维护 building 和 done。命中 done 直接复用。再次进入 building 时才分配或复用 BaseTypes.rec。完成构造后若存在占位对象，对它调用一次 fill(具体类型)，将占位对象存入 done。普通定义直接缓存具体类型。失败丢弃本次环境。
3. [RecClass#fill](https://github.com/tuminfei/ic_agent/blob/dd28cf087c1efea7397a51130662c0afdeca8fb8/lib/ic_agent/candid/recursive.rb) 禁止绑定另一个 RecClass。必须先归并裸别名。检查服务方法最终指向 func，拒绝重复方法、非法模式和带返回值的 oneway。对递归服务从已校验的签名读取参数，避免在未绑定时展开类型。
4. 语法成功不保证可以序列化。用 [TypeTable](https://github.com/tuminfei/ic_agent/blob/dd28cf087c1efea7397a51130662c0afdeca8fb8/lib/ic_agent/candid/type_table.rb) 实测互递归、多入口和共享子图的编码与解码。比较引用关系和类型语义，避免比较含 object_id 的内部名字。

### 字段编号与兼容风险

AST 区分数字、文本和省略标签。按源码顺序从 0 分配，显式标签将下一隐式编号设为该标签的实际 ID 加一。文本用 UTF-8 字节计算 Candid 哈希，数字直接取值。检查 uint32 范围和 ID 冲突后再按编号排序。服务方法按文本名处理。

[Utils.label_hash](https://github.com/tuminfei/ic_agent/blob/dd28cf087c1efea7397a51130662c0afdeca8fb8/lib/ic_agent/utils.rb) 将 Ruby 键 `_7_` 解释为编号 7，但 DID 文本 `"_7_"` 的哈希为 4736615。不能将两者提前压成同一个键。建议在 [record/variant 编解码](https://github.com/tuminfei/ic_agent/blob/dd28cf087c1efea7397a51130662c0afdeca8fb8/lib/ic_agent/candid/constructed.rb) 内部传递显式字段 ID 和 Ruby 键，保留旧 Hash 构造入口。两者同现时 Ruby 键的对外映射需单独评审，解决前明确拒绝无法无损表示的组合，禁止静默覆盖或发错编号。

## 验证与回退

以下均为按上述固定规范手写的合成输入，预期由规则推导。首行两种格式、嵌套函数和引号方法名在旧解析器的独立探测中失败。其余为拟新增测试，尚未执行。

| DID 或片段 | 预期 |
| --- | --- |
| `service : { f : (nat, text) -> () query; }` 和多行形式中写作 `(nat,text)` | 两种格式都得到两个参数，原文摘要各自保留 |
| `service : { f : (func (nat, text) -> ()) -> () query; }` | 外层 1 个参数，内层 2 个 |
| `type F = func () -> (text) query; service : { "get-name" : F }` | 解析别名，invoke 使用原名。另测直接写出函数签名 |
| `type A = B; type B = opt A; service : { f : (A) -> (B) }` | 绑定一次，有限值可往返。改成 B = A 则拒绝 |
| `type A = opt B; type B = record { a : A }; service : { f : (A,B) -> (B,A) }` | 互递归，两个入口均能编解码 |
| `record { 7 : nat; text }`、`record { 97 : nat; a : text }` | 前者 ID 为 7、8，后者因 a 的哈希为 97 拒绝 |
| `record { 7 : nat; "_7_" : text }` | 两个不同 ID。适配器无法表示时明确失败 |
| 空服务、尾随垃圾、未闭合块注释、重复声明、未定义类型、非法方法别名、超限输入 | 空服务产生空方法表，其余按阶段报错。非法显式 DID 零请求 |

### 分批交付

1. 先冻结旧 [Parser](https://github.com/tuminfei/ic_agent/blob/dd28cf087c1efea7397a51130662c0afdeca8fb8/lib/ic_agent/ast/parser.rb) 的 parse 返回、tree、ic_types_obj、ic_service_methods、ic_type_by_name 与 [Writer](https://github.com/tuminfei/ic_agent/blob/dd28cf087c1efea7397a51130662c0afdeca8fb8/lib/ic_agent/ast/writer.rb) 三种输出。保留旧入口，新增内部编译入口。旧节点类身份和可变 elements 是否对外承诺需评审。
2. 单独引入词法器、语法树与类型校验。在测试中并列运行两条路径。对同一批输入运行固定 Rust IDLProg 和 check_prog，Go ParseDID 和 TypeEnv 分开记录，JS 核对编码。保留差异清单和失败样本，禁止用 Ruby 输出生成期望。
3. 接入 Actor 前验证 ICP-015 至 018。覆盖旧 hex、四种来源方法表等价、非法显式 DID 不回退、同名异签名交替与并行各 100 次。对小型服务、大型接口、共享别名和深层类型分别记录冷加载、重复构造耗时和对象分配。暂不承诺提速。
4. 切换后移除 Canister 私有构树代码。待兼容适配、RBS 和迁移说明通过评审，再独立清理六份 grammar、旧节点、入口 require、依赖、锁文件和 [打包清单](../../test/package_files.txt)。按 [验收要求](../../ACCEPTANCE.md) 做断网双种子回放、独立安装及无 Git 打包验证。

若方法表、字段编号、调用路由或兼容样本出现未解释差异，维护者停止切换，逆序撤销清理和接入提交，保留离线保护与失败样本。运行时解析失败不自动尝试旧解析器或其他来源。未知结果的更新只按原请求 ID 查询，禁止重发。
