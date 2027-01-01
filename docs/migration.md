# Migrating from ic_agent 0.2.1

## Identity and signing

The positional constructor and legacy mnemonic derivation remain available.
Use a 64-digit hex private key, an empty string for secure generation, or
`Identity.anonymous`. Anonymous envelopes omit authentication fields.
`Identity#to_pem` now exports unencrypted PKCS#8. The old malformed export
used a public-key header for private bytes. Keep it private and re-export
from the original trusted key source. Use `Identity.from_pem(pem, password: ...)`
to import a standard Ed25519 or secp256k1 key. Never log keys or PEM.

```ruby
identity = IcAgent::Identity.new
external = IcAgent::ExternalIdentity.new(identity.der_pubkey) do |bytes|
  identity.sign(bytes).last
end
raise unless external.sender.to_s == identity.sender.to_s
```

An external signer receives domain-separated bytes and returns a 64-byte
signature. The adapter validates the signature. DelegateIdentity validates
Ed25519 and secp256k1 links, expiry and target restrictions. Unsupported keys,
modified chains and disallowed call types raise VerificationError. Use Agent
for delegated calls so it can supply the signed target and request kind.

## Interoperability evidence

[IC HTTPS interface](https://docs.internetcomputer.org/references/ic-interface-spec/https-interface/),
retrieved 2026-12-28, HTML SHA-256
`725fdb186aaf3b094325052e95f34514736b4b0154fb8fdecd883da768db9ef2`.
Disposable identities are generated in memory for each run. The Rust and JS
fixtures pin ic-agent 0.51.0 and @icp-sdk/core 6.1.5. Install with
`npm ci --ignore-scripts --prefix test/interop/js` and
`cargo build --locked --manifest-path test/interop/rust/Cargo.toml`.
Disconnect networking before `bundle exec ruby test/interop/check.rb`.

## Candid bytes

`Candid.encode` and `decode` retain the hex interface. Use `encode_bytes`
and `decode_bytes` for binary strings. Text lengths count UTF-8 bytes.
Unsigned lengths, field IDs and nat values use unsigned LEB128. Decode
rejects incomplete or trailing bytes and malformed UTF-8. Limits are 16 MiB
of input, 10,000 type entries, 128 recursive levels, one million collection
entries and 1024 bytes per LEB128 integer. Expected record types map field IDs
back to names. Options remain empty or single-element arrays.

## Actor isolation

`Actor.new(agent, id, did)` and the positional `Canister` constructor bind
methods to the instance. Use `actor.invoke('class', ...)` for reserved names.
Explicit DID text takes priority over a cache entry keyed by `[id, version]`,
a caller-supplied public metadata reader and the legacy interface query.
The selected `did_source` and `did_sha256` are available on the instance.
Invalid explicit input raises ValueError without fetching another source.

### DID text and schema inspection

The new parser accepts single-line services, compact parameter lists, quoted
names, nested callbacks, constructor signatures and recursive type aliases.
The public Actor and Canister calls, routing and return shapes are unchanged.
For example, constructing this actor does not make an HTTP request.

```ruby
require 'ic_agent'

did = 'type Get = func (nat,text) -> (text) query; service:{ "get-name":Get }'
actor = IcAgent::Actor.new(Object.new, 'offline', did)
raise unless actor.respond_to?('get-name')
```

Resolve imports before passing text to the SDK. Imports never trigger file or
network reads. All declarations are checked, including unused types. Syntax
and semantic diagnostics inherit from IcAgent::ValueError and report UTF-8
byte offsets and 1-based line and character positions. Limits are 4 MiB,
250,000 tokens including EOF, 96 levels of nested type syntax or compiled
type depth, and 250,000 expanded nodes per compiled type. Use quoted
`"principal"` as a field label for interoperability. The SDK still accepts
the bare `principal: principal` field used in the legacy NFT fixture.

Use string keys for records and variants. Anonymous and numeric fields use
`_N_`. When a literal text field already uses that key, the numeric field
uses `_0xN_` with lower-case hexadecimal digits. For example, the input
`record {7:nat; "_7_":text}` accepts `{ '_0x7_' => 42, '_7_' => 'ok' }`.
If both spellings are occupied by text fields the SDK raises ValueError.
Direct Candid::BaseTypes constructors retain the old numeric-key convention.

Parser queries and Writer projections remain available. The returned views
are read-only. Treetop node identity, mutable parser internals, StatementParser,
Assembler and direct requires of old grammar files are no longer provided.
Use `require 'ic_agent'`, `IcAgent::Ast::Parser.new.parse(did)` and
`IcAgent::Ast::Writer.new(tree).write(:array)` for inspection. Writer output
is a diagnostic projection and does not preserve comments or source formatting.

## Certified protocol

Routes follow the IC HTTPS interface pinned above and Rust ic-agent 0.51.0.
Queries and state reads now use v3, updates use v4, and status remains on v2.
For a subnet-specific call supply `Subnet.new(id)` as the effective route.
Only management canister creation and list_canisters use subnet calls and
queries. No fallback to a legacy write occurs.

Query signatures are checked by default against certified subnet node keys.
Offline adapters replaying unsigned fixtures must explicitly pass
`verify_query_signatures: false`. An authenticated node reply is distinct
from canister certified data. Verify the latter with
`Certification.new(root).certified_data!(cert, canister_id, expected)`.
The mainnet DER root comes from the ic-agent 0.51.0 constant IC_ROOT_KEY.
A local root must be supplied explicitly as the fifth Agent argument.
Leaf and query timestamps allow five minutes of age, delegations fourteen
days and future skew one minute. Unknown and absent paths have distinct
`Certificate.lookup_result` states. SystemState aliases SyetemState.

Use `update_raw` for a single submission with certified synchronous response
or polling after 202. Rejections expose a source of query, certified or
non_replicated. Missing terminal results and transport loss preserve the ID.
Use `agent.wait(effective_id, request_id, timeout: 30)` for subsequent
status reads. Polling uses monotonic time and can only sleep for its remaining
budget. HTTP connect and read timeouts remain separate.

## ICP-019 through ICP-025

Use `IcAgent::Standards::Account.new(owner, subaccount: bytes)` with a principal
and an optional 32-byte string. Ledger amounts and fees are nonnegative
integers in base units. Timestamps are nanoseconds. Preserve the transfer
arguments and original request ID for reconciliation. A Duplicate result
points to an earlier transaction. Never automatically resubmit.

| Class under Standards | Routing and result |
| --- | --- |
| Ledger | ICRC-1 balance_of, metadata and fee are queries. ICRC-2 allowance is a query. transfer, approve and transfer_from return the original Ok/Err variant. |
| CyclesLedger | Inherits ledger operations. withdraw sends integer cycles to a canister. This does not call Wallet or deploy code. |
| Management | Destination aaaaa-aa. Create and list use explicit subnet routes. Lifecycle, settings, code and status use the argument canister_id. Unsupported methods fail before transport. Provisional creation is for local networks. |
| Blocks | each_block yields index and value, follows ledger-selected archive query callbacks with a bounded request count, and raises on gaps or duplicate ranges. Use only trusted ledger IDs. |
| NFT | ICRC-7 owners and transfer, ICRC-37 approve, revoke and transfer_from preserve optional results by batch index. An absent result is not a success. |
| Governance | Only get_neuron_ids, get_neuron_info, get_proposal_info, list_proposals and get_pending_proposals are exposed. Optional values are [] or [value]. No votes. |

Legacy Common::Ledger uses account identifiers and e8s records. Common::CyclesWallet
retains its canister-specific commands, roles and decoded actor results. Neither
is automatically converted to ICRC accounts or bare integer amounts.
The packaged descriptors are generated from the revision URLs in
[interfaces.json](protocol/interfaces.json). Check each DID SHA-256 before
running `cargo run --locked --manifest-path test/interop/rust/Cargo.toml --bin interfaces -- INPUT.did`.
Compare stdout byte-for-byte with the matching lib/ic_agent/interfaces JSON.
The offline ledger and NFT tests use simulated state. Only the PocketIC test
exercises real local management and Counter calls.

### Account identifier change

For integer subaccounts from 10 onward, the old helper packed each decimal
digit separately. The candidate hashes the 32-byte big-endian integer.
The resulting account identifier may change. Record both old and new
addresses and verify balances and ownership before directing any funds.
Changing the helper does not move the balance. Values outside the unsigned
256-bit range now raise ArgumentError. ICRC Account takes raw bytes instead.

### Legacy entry points and timeouts

Common::Management#call and Common::Governance#query use the pinned interfaces
with the existing agent. The legacy Governance canister accessor now exposes
a read-only adapter returning arrays of results, including nested arrays for
vector returns. It does not expose voting or other governance updates.
Its governance-legacy descriptor is generated with the same Rust tool from
Common::Governance::DID_FILE (SHA-256
`6564ed578bc4faa500aa2e712505a8f0f125a6d0bcd07b75926d96fce53edce0`).
The old runtime parser could not load this service constructor.

A positive update timeout bounds submission and status reads. A timeout
during a blocked call raises UnknownOutcomeError with the original request
ID. A zero timeout retains the old submit-once, no-poll behavior. Never
treat a deadline as evidence that the write was rejected.

### Batch and history consistency

For ICRC-7 and ICRC-37 mutations, a response prefix containing
`GenericBatchError` preserves its successful and failed entries. Remaining
indices get empty options. Reconcile before taking any further action.
An incomplete owner query still raises ProtocolError. ICRC-3 traversal
uses the first reported ledger length as a bound. A page contradicting
the requested snapshot raises ProtocolError instead of ending early.

## 1.0.1 to 1.1.0

Use Candid.encode_bytes and decode_bytes for binary payloads. The encoder
returns an ASCII-8BIT String. Decoding leaves the caller's string untouched.
Candid.encode and decode still exchange hex, including uppercase input.
The input limits remain 16 MiB of bytes or 32 MiB of hex. Invalid argument
errors no longer echo the argument value. Match on error class instead of text.
Agent.query_raw and update_raw still take hexadecimal arguments. Signed
replies decode directly from the transport bytes. Timeouts and unknown
outcomes retain the original request ID. Use wait to resume and avoid
submitting the same update again.

## Agent 并发与回执（1.1.0 · Epic #55）

原有 query_raw、update_raw、submit 和 wait 继续可用。旧的 timeout: 0 仍会提交一次。正数更新期限从签名前开始计算，准备阶段超时会抛出 IcAgent::TimeoutError，此时尚未提交。提交后结果不明会抛出 IcAgent::UnknownOutcomeError，请保存其二进制 request_id 并查状态，切勿自动重发。

第三个 Agent 构造参数 nonce_factory 从本版开始生效。nil 保持原来的请求内容。显式工厂每次独立更新调用一次，应返回 1 到 32 字节的 ASCII-8BIT 字符串。它影响请求 ID 和去重行为。多个线程使用同一个 Agent 时，外部签名器、客户端和工厂必须支持并发。调用会固定配置引用，请勿原地修改身份、根、类型对象或客户端。

```ruby
require 'securerandom'
agent = IcAgent::Agent.new(identity, client, -> { SecureRandom.random_bytes(16) })
receipt = agent.submit_update(id, method, arg_hex, returns, effective_id)
result = receipt.wait(timeout: 30, cancelled: -> { stopped? })
# 进程重启后，使用相同网络、信任根、身份、有效路由及返回类型
resumed = agent.resume_update(effective_id, original_binary_id, returns)
result = resumed.wait(timeout: 30)
```

submit_update 会阻塞至首次响应，不启动后台线程。200 认证终态在回执中复用，202 在 wait 时才查询。每次 wait 有独立预算，取消在轮询边界检查，仅停止本地等待。若收到非复制拒绝，提交入口直接抛出 RejectError。回执含运行时上下文，禁止序列化整个对象。业务方只保存恢复所需的路由、网络、身份引用、类型版本和 ID。建议以 64 位 hex 存储 ID，恢复前检查长度和字符并用 [hex].pack('H*') 转回 32 字节。

```ruby
pool = IcAgent::PersistentTransport.new(url, size: 4)
begin
  reader = IcAgent::Agent.new(identity, IcAgent::Client.new(transport: pool))
  results = reader.query_many([[id, 'get', '4449444c0000']], concurrency: 4, timeout: 10)
  results.each { |item| handle(item.index, item.value, item.error) }
ensure
  pool.close
end
```

query_many 只调用 query_raw，输入为 3 至 5 个位置参数组成的数组，不接受 update 调度。按输入顺序返回结果，每项包含从 0 开始的 index、value 和 error。并发数为每批 1 至 64 个工作线程，默认 4，外层调用等待本批完成。排队时间计入总预算，过期项返回 TimeoutError。多个批次可共享同一连接池限制总连接数。连接池只接受 HTTP(S) origin，不携带路径、凭据或查询参数。显式 read_retries 仅用于只读路径，重试间加入随机退避。默认仍使用 Faraday，默认重试次数为零。

## 1.2 certified reads

Use `metadata: IcAgent::SystemState.did_metadata(agent)` when constructing
an Actor to require a certified candid:service after explicit DID and versioned
cache checks. Only `allow_legacy: true` permits the legacy query on proven
absence. Missing proof and invalid certificates raise VerificationError.
`canister_metadata(agent, id, name)` returns bytes or nil for proven absence.
`subnet_metrics(agent, subnet_id)` returns string keys and integer counters.
`api_boundary_nodes(agent, effective_id)` returns node IDs, domains and
addresses. Synthetic metrics follow agent-rs 775186dc response_authentication.rs
(named keys, optional high word) and agent-go cbc210ab subnet.go (packed keys).
The existing SyetemState spelling remains valid.

### Multi-origin transport (#68)

Pass `transport: routes, read_retries: 1` to Client, with
`routes = IcAgent::RouteProvider.new(['https://ic0.app', 'https://icp-api.io'])`.
Use one provider per trust root. Each origin gets an independent persistent
pool. The next attempt rotates and avoids a failed origin for two seconds
when another origin is available. Writes have one attempt.
`routes.discover!(agent, effective_id)` explicitly refreshes certified hosts
(up to 64 total). Failure restores configured hosts and raises. Call
`routes.close` after use. Active requests release their own pools on return.

### Opaque replies and deadlines (#69)

Use `agent.query_bytes(id, method, payload.b, effective_id, timeout: 5)`
or `agent.update_bytes(id, method, payload.b, effective_id)` for a binary
String on both sides. The fourth argument is the optional effective target.
There is no Candid conversion, even for DIDL-prefixed replies. On
UnknownOutcomeError call `agent.resume_update(effective_id, error.request_id, bytes: true).wait`
with the original identity and route. Never submit again to obtain a reply.
Existing raw methods retain positional return types, hex arguments and
automatic DIDL decoding.

query_raw and query_bytes accept timeout in seconds (nil keeps the existing
transport limits). query_many retains its shared timeout, including queue
time. All three accept a thread-safe `cancelled: -> { ... }` predicate.
Cancellation is cooperative at phase boundaries and before retries. In-flight
I/O may run until its timeout. The monotonic deadline covers signing, reads,
backoff, verification and decoding. Ruby cannot promptly interrupt every
native extension or third-party adapter. Late results are discarded.
TimeoutError represents a deadline or local query cancellation. Batch errors
stay at the input index. UpdateReceipt cancellation still affects only that
waiter.

## 1.3 release

CRuby 3.4 remains the minimum. Existing positional routes, hex inputs,
string keys and SyetemState continue to work. See the [SDK guide](sdk-guide.md)
for examples of all new calls. The following features are opt-in.

- Agent and Client accept an observer. Pass the same thread-safe callback
  to both if you need transport and query timing. Avoid blocking callbacks.
- SystemState timestamps return integer nanoseconds or nil for proven absence.
  Log ranges require an exclusive end. The bounded iterator can raise
  ProtocolError after yielding entries. Persist the last consumed index.
- The new ic-agent executable writes Ruby and RBS files from a local DID.
  Use a dedicated directory and run --check in CI. Existing Actors need no
  regeneration. Recursive positions can use untyped in generated RBS.
- Identity accepts the p256 key type and imports prime256v1 PEM. Changing
  keys changes your principal. Existing Ed25519 and secp256k1 keys still work.
- Optional [native verification](../native/README.md) uses an explicitly
  loaded library. No new dependency is needed for the default Ruby backend.
  The benchmark for the optional library does not apply to default installs.

To roll back, drain work, reconcile outstanding writes by the original
identity, effective target and request ID, then close pools. Restore the
previous application, gem and lockfile together. Retain the same trusted
root and verification settings. Never resubmit an uncertain update.

## 1.4.1 release

Management.stored_chunks now adds a random 16-byte nonce by default for
each new inventory request. This avoids reusing an earlier list after a
confirmed upload. Caller-supplied nonce factories remain responsible for
unique values. Public signatures, upload and install policies are unchanged.
Before reverting to 1.4.0, reconcile outstanding requests by ID and avoid
same-expiry inventory reuse with a fresh nonce factory on a dedicated Agent.

## 1.4 release

- Continue to use CRuby 3.4 or newer. Existing hex and array views remain
  available. Select BaseTypes.blob and a binary String for bulk bytes.
  The optional blob_limit keyword applies to decode and decode_bytes.
- Projects using agent-go v0.9.2 should check non-ASCII record labels
  before exchanging Candid. Its label hash can differ from the UTF-8 byte
  hash used by Ruby and agent-go v0.10.0-alpha. See the
  [recorded wire comparison](v1.4-evidence.md).
- SystemState.canister_module_hash returns nil for certified absence and
  raises VerificationError for incomplete proofs or a malformed digest.
- New chunk and snapshot methods return UpdateReceipt. Wait for the
  terminal response before relying on the result. Deployment requires
  query verification and captures the caller configuration at construction.
  See [deployment and recovery](sdk-guide.md#execute-and-reconcile).
- To roll back the SDK, stop new operations, reconcile outstanding IDs
  using their original sender and effective route, close the pools and
  restore 1.3.0 with its lockfile. This does not restore canister state.
  Keep response verification enabled. Never replay an uncertain update.

## 1.5.0 release

Ruby support and positional arguments are unchanged. Agent.submit_update
accepts binary: true for an ASCII-8BIT Candid argument and still decodes the
reply using return_type. Hex input remains the default. The optional
cancelled callback is checked before submission. Custom agents overriding
submit_update retain the hex adapter. When opting into deployment timeouts
or cancellation, make sure overrides forward those keywords.

Snapshot metadata and segment reads get fresh nonces by default. A custom
nonce factory retains precedence. Keep snapshot contents out of logs.
See the [SDK guide](sdk-guide.md#subnets-deployment-and-snapshot-reads-150-release)
for range provenance, cancellation and recovery. Before reverting to 1.4.1,
reconcile every outstanding write using its effective route and request ID,
return to hex submissions and remove calls to the new helpers. Retain the
same pinned root and network isolation. The batch experiment is test-only.

## 1.6.0 release

Existing positional calls and hex inputs remain valid. The built-in Agent uses
binary arguments for typed calls. Subclasses and overridden raw methods keep
the hex adapter and cannot opt into CallOptions. Regenerate clients to use
the optional options keyword. Remove it to roll back. Use the default route
strategy for round robin. Preserve outstanding update IDs when switching
versions. No change to Ruby support or the subnet_info return shape.
See the [guide](sdk-guide.md#calling-applications-in-160).

## 1.7.0 release

The [new operations](sdk-guide.md#working-with-170) are opt-in. Existing
positional routes, hex arguments, synchronous methods and runtime dependencies
remain available. Async handles return the regular query result. Signed queries
accept binary envelope bytes and return binary replies. Snapshot imports return
the new binary ID. Keep the journal private and preserve it during rollback.

To revert, stop accepting new operations, cancel and drain pools, and reconcile
pending uploads with their original controller, root, target and request IDs
before switching back to 1.6.0. Retain a 1.7.0 worker for incomplete imports.
Never automatically replay writes, load a partial snapshot or clear shared chunks.

Development checkpoints created by the first PR #111 commit used a JSON
metadata digest. The reviewed implementation binds Candid bytes, including
non-finite floating-point globals. Finish any in-flight development imports
with their original checkout and journal. Do not reset a journal on mismatch.

## 1.8.0 release

Keep the synchronous and hex APIs. The new query_async helper reserves that
Ruby name on Actors and regenerated clients. If the DID has a method named
`query_async`, call `invoke('query_async', ...)` explicitly. Regenerate the
client and its RBS together. Root key assignments now copy and freeze the
binary value. Assign a new trusted key explicitly instead of mutating bytes.

The [signed update flow](sdk-guide.md#working-with-180) is opt-in. It requires
a durable private record and independent expected values. Keep the record,
trusted root, original sender, route and request ID during rollback. Drain
query pools and stop new submissions first. Retain a compatible reader for
pending updates until reconciliation. Never repeat an uncertain update.

## 1.9.0 release

The Ruby minimum remains 3.4. Regenerate clients for typed submission,
recovery and query batches. If a DID exports `submit_update`, `resume_update`
or `query_many`, call the remote method with `invoke` to avoid Ruby helper
collisions. A DID defining `submit_update` disables the new submission helper.
Use the original DID for pending receipts. The mainnet catalog
requires an explicit network and chain ID for ERC-20 assets.
See [return values and errors](sdk-guide.md#working-with-190).
Before rolling back, stop submissions and retain the current status reader
until every pending request is reconciled. Keep local roots isolated.

## 1.10.0 release

Existing raw-ID recovery remains available. Regenerate clients to use
`restore_update`. If a remote method has that name, call it through `invoke`.
DID digests are frozen. Keep exact DID bytes and original credentials with
each operation reference. See [recovery](sdk-guide.md#recover-a-typed-update-after-restart).

Bridge previews now reject malformed recipients before querying. Bitcoin
accepts mainnet Base58Check, SegWit v0 and Taproot v1. Dogecoin accepts
mainnet Base58Check. Solana checks a 32-byte Base58 public key. Ethereum
accepts uniform case or a verified EIP-55 checksum. Mixed case fails closed
when OpenSSL lacks KECCAK-256. Ethereum and Solana addresses alone cannot
prove network or ownership. Check the network independently. Previews remain
non-executable. Keep the ledger fee separate from the estimated bridge fee.
Dogecoin amount errors retain the raw variant and a nil estimate.

To roll back, stop new submissions, drain workers and preserve tokens, keys,
original request IDs and terminal results. Recover pending operations with
the original version or use trusted raw IDs on 1.9.0 with the same sender,
root and route. Never replace proof verification with Index history.

## 1.11.0 release

Proxy plans redact request details in both `inspect` and `to_s`. Proxy replies
and certified rate leaves require an exact result count. General Candid
decoding retains projection unless you pass `exact_arity: true` to `decode_bytes`.
Batch cancellation validates the entire array of distinct query handles first.

Ruby 3.4 remains the minimum. The default HTTP transport is unchanged.
Actor type descriptions and nested types returned by Interface#signature are
read-only. The top-level argument and return arrays remain independent copies.
Construct your own Candid types if you need to edit fields. The cache retains
up to 32 compiled small DID schemas in process memory. It never stores request
values or agent credentials. Proxy plan inspection now hides argument bytes.

Keep the old certified_blocks API if you do not need checkpoints. Store
certified_since positions with integrity protection under the correct network,
root and ledger. A position outside the last 1,000 blocks requires separate
reconciliation. Never drop the checkpoint automatically. On rollback, stop
new submissions, drain query pools, retain checkpoints and update records,
then restore 1.10.0. Resolve uncertain updates using the original identity,
trust root, effective route, DID and request ID. Never resubmit on timeout.

## Upgrading from 1.11.0

Version 1.12.0 keeps Ruby 3.4 as the minimum. Keep existing
identity and transport setup unless you explicitly need the new profiles.
New route limits reject excess work immediately. Budget reads separately
and reconcile uncertain writes with the original request ID.

Regenerate typed clients into a temporary directory and run Steep before
replacing old declarations. Record keys remain strings. Preserve binary
encoding on blobs. Repeated decodes can share an immutable wire description,
so never use the identity of a type object as an application cache key.

Store the entire JSON checkpoint from `sync_verified` in the same transaction
as the imported block. Older height-only cursors lack proof and scope.
Keep a copy of the old cursor during migration. See the
[production guide](production-guide.md) and [usage guide](sdk-guide.md#working-with-1120).

## Upgrading from 1.12.0

The development build retains CRuby 3.4+, existing byte arrays and the
default in-memory Ledger path. Observers now receive a `sign` phase for
online request signing. Allow extra phase names in event consumers.
AI sessions account for message bytes as well as cycles and turns. Supply
`context_bytes:` explicitly for smaller limits. Tool IDs are unique within
a session. A tool result requires a matching outstanding ID.

Static-site response certification is an explicit API. Continue using
`HttpGateway#get` for the original full-request profile. Do not call
`download_site` to recover from a failed proof. See the
[development guide](sdk-guide.md#working-with-1130).

To roll back, stop new submissions, drain workers and preserve signed request
IDs, sender, network, root and route. Reconcile pending requests before
changing the deployment. Persist ordinary checkpoints only. Spool files are
private to a single call and cannot be used for recovery across restarts.

## Upgrading from 1.13.0

Ruby 3.4 remains the minimum. Re-generate clients from trusted local
DIDs to enable per-method async helpers. Generic recovery calls remain
available. See [the 1.14 guide](sdk-guide.md#working-with-1140).

- A permission denial or malformed response now consumes the one-use
  approval. Obtain new consent for the exact call before trying again.
- AgentConfig is opt-in. Its block owns transport resources. Allocate
  pools inside its lifetime, drain them and close them before returning.
- Keep the trusted identity manifest separate from advisory listings.
  A short destination write raises IOError even after valid proofs.
- Temporary Ledger storage remains explicit. It trades disk I/O for
  memory. Existing committed checkpoints retain their original format.
- For rollback stop scheduling work and drain active requests. Reconcile
  outstanding updates with the same sender, network, trusted root,
  route and request ID before reverting the gem and generated clients.
  Keep test-network and production state separate.

## From 1.14 to 1.15

Ruby 3.4 remains the minimum. HTTP limits, temporary downloads, model
allowlists and durable typed submissions are optional. Configure a custom
transport directly. A limit violation is a TransportError subclass on
reads and an UnknownOutcomeError with the original request ID on submits.
The AI client accepts at most 16 tool calls per reply. Review integrations
that used larger batches. The existing typed recovery token API is
unchanged. FileRecovery uses operation-specific keys and its own reconcile
method. See the [SDK guide](sdk-guide.md#working-with-1150).

Request fresh ICRC-25 permissions before each new wallet call. Starting a
grant or a new query invalidates the previous query ID. A successful call
construction consumes its response across approvals. AI snapshot export
and restore require an actively verified client with the same identity and
trusted root as the supplied Agent.
