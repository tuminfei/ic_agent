# Using the Internet Computer SDK for Ruby

Use `ic_agent` to encode Candid values, call a canister from Ruby and verify
its responses. Start with the [offline example](#encode-and-decode-candid).
Then [run a local counter](#run-a-local-counter) to see how a query, an update
and a status check fit together.

[Install](#install) · [Choose an API](#choose-an-api) · [Identity and trust](#identity-and-trust) ·
[Recovery](#recover-an-update) · [Certified state](#read-certified-state) ·
[Binary calls](#send-and-receive-bytes) · [Concurrency](#run-bounded-queries) ·
[Gateways](#use-multiple-gateways) · [Ledgers](#read-an-icrc-ledger) · [Errors](#handle-errors)

## Install

Use CRuby 3.4 or later. Use the published [1.14.0 release](#working-with-1140) or a checkout for [1.15.0 development](#working-with-1150). For a Bundler application, add the gem to your
Gemfile and run `bundle install`.

```ruby
gem 'ic_agent', '1.14.0'
```

To work from a local checkout, replace the Gemfile entry above, adjusting
the path relative to your application's Gemfile.

```ruby
gem 'ic_agent', path: '../ic_agent'
```

Check which version your application actually loaded.

```sh
bundle exec ruby -ric_agent -e 'puts IcAgent::VERSION'
```

If installation fails while compiling `rbsecp256k1`, follow the
[native build instructions](../README.md#building-a-candidate-from-source).
See the [migration guide](migration.md) before upgrading from 0.2.1.

## Encode and decode Candid

Save this as `hello.rb` and run `bundle exec ruby hello.rb`. This example
uses no network, canister or credentials.

```ruby
require 'ic_agent'

types = IcAgent::Candid::BaseTypes
args = [{ type: types.text, value: 'hello' }, { type: types.nat, value: 42 }]
bytes = IcAgent::Candid.encode_bytes(args)
values = IcAgent::Candid.decode_bytes(bytes).map { |item| item.fetch('value') }
p values                         # ["hello", 42]
p bytes.encoding == Encoding::BINARY  # true
p IcAgent::Candid.encode([])     # "4449444c0000"
```

Each argument has a type and a value. Use Ruby integers for `nat` and
`int`, UTF-8 strings for `text`, `[]` or `[value]` for `opt`, and hashes
with string keys for named records. A method with no arguments still needs
an encoded empty argument list when called through Agent.

## Choose an API

| If you have… | Use | Successful return |
|---|---|---|
| A service description (DID) | `Actor#invoke` or an Actor method | Array of Ruby values, e.g. `[42]` |
| Hex-encoded Candid arguments | `query_raw` or `update_raw` | Candid result entries with string keys, or bytes for a non-DIDL reply |
| A write whose status you need later | `submit_update` then `wait` | An UpdateReceipt, then the decoded result |
| An opaque payload, even one starting with DIDL | `query_bytes` or `update_bytes` **(since 1.2)** | A binary Ruby String |
| An ICRC ledger | `Standards::Ledger` | Method-specific value, e.g. an integer balance |

An Actor uses the DID to encode arguments and choose query or update.
Use `actor.invoke('method-name', arg)` for names that collide with Ruby
methods or are awkward to call directly. Each Actor owns its method table.

## Identity and trust

A Client handles HTTP. An Agent combines the client, the caller's identity
and the root key used for verification. Constructing these objects makes
no network requests.

```ruby
require 'ic_agent'

identity = IcAgent::Identity.anonymous
client = IcAgent::Client.new
agent = IcAgent::Agent.new(identity, client)
puts agent.get_principal.to_str   # 2vxsx-fae
```

Use anonymous access only when the service allows it. `IcAgent::Identity.new`
creates a disposable signing identity. Generating a new one on every start
changes your principal. For a persistent caller, load the same key with
`IcAgent::Identity.from_pem(pem)` from your application's secret store, or
use `ExternalIdentity` with a signer. Keep private keys and signed envelopes
out of logs and source control.

The default Agent pins the mainnet root and verifies query signatures.
A verified node signature identifies the signer. When you need proof that
a value belongs to certified state, use a certified read or verify the
application's witness. Never replace the mainnet root with a status response.

## Run a local counter

The repository includes a [counter DID](../test/pocketic/counter.did),
a compiled test canister and a [PocketIC harness](../test/pocketic/README.md).
To run the existing integration test, provision the pinned PocketIC binary
as described there, then run these commands in the SDK checkout.

```sh
npm ci --ignore-scripts --prefix test/pocketic
export POCKET_IC_BIN=/absolute/path/to/pocket-ic
bundle exec rake test:integration
```

The harness starts and stops two fresh instances. The following standalone
example is for a **running, disposable local instance** with the same counter
installed. Save it as `counter_demo.rb`. Pass the HTTP gateway port and
canister ID from your local fixture as arguments. The gateway port differs
from the PocketIC control server port. The harness above stops its instances
before it exits.

```sh
bundle exec ruby counter_demo.rb "$GATEWAY_PORT" "$CANISTER_ID"
```

```ruby
require 'ic_agent'

port = Integer(ARGV.fetch(0))
raise 'Invalid port' unless (1..65_535).cover?(port)
id = IcAgent::Principal.from_str(ARGV.fetch(1)).to_str
client = IcAgent::Client.new("http://127.0.0.1:#{port}")

# Only trust status from the disposable loopback instance you started.
status = IcAgent::CBOR.decode(client.status)
status = status.value if status.is_a?(IcAgent::CBOR::Tagged)
root = status.fetch('root_key')
raise 'Expected a local root' if root == IcAgent::IC_ROOT_KEY

agent = IcAgent::Agent.new(IcAgent::Identity.new, client, nil, 240, root)
did = 'service : { get : () -> (nat) query; increment : () -> (nat); }'
counter = IcAgent::Actor.new(agent, id, did)
before = counter.invoke('get').first

args = IcAgent::Candid.encode([])
receipt = agent.submit_update(id, 'increment', args)
after = receipt.wait(timeout: 30).first.fetch('value')
raise 'Unexpected counter value' unless after == before + 1
p counter.get                    # [1] on a fresh instance
```

This example submits exactly one increment. Calling `counter.increment`
would submit another update. For the next examples, keep the same local
Agent, ID and counter in scope.

## Recover an update

`submit_update` waits for the initial HTTP response. If a verified terminal
reply is already available, the receipt can return it immediately. Otherwise
`wait` polls for status. Repeated waits on the same receipt reuse its terminal
result. Cancelling a local wait leaves the submitted operation in place.

For restart recovery, persist the 32-byte request ID, effective route,
network and a reference to the original identity. Use a secure store for
identity material. A disposable in-memory identity cannot survive a restart. The counter's effective route is its canister ID.
Management calls can have a different effective target.

```ruby
# Continue the local example. These calls only read status.
saved_id = receipt.request_id.unpack1('H*')
route = receipt.effective_id
restored = agent.resume_update(route, [saved_id].pack('H*'))
p restored.wait(timeout: 30).first.fetch('value')  # 1
```

If submission itself raises `IcAgent::UnknownOutcomeError`, a receipt may
never have reached your code. Use `error.request_id` and the original
effective target with `resume_update`. **Do not resubmit the write.** If
status is no longer available, reconcile with application state before
deciding what to do next. The [recovery test](../test/pocketic/counter.rb)
simulates losing the response after the local gateway accepted the write.

## Read certified state

**Since 1.2.** For a canister that publishes a public `candid:service`
metadata entry, let the Actor load its certified DID. The counter example above uses an explicit DID. The function below requires a publishing
canister when called.

```ruby
def certified_actor(agent, id)
  source = IcAgent::SystemState.did_metadata(agent)
  IcAgent::Actor.new(agent, id, metadata: source)
end
```

An explicit DID takes priority, followed by a matching versioned cache
entry. An invalid explicit DID raises an error without fetching another
interface. The callback fails closed by default. Pass `allow_legacy: true`
to `did_metadata` only if a proven absence should allow the legacy query.
Incomplete proofs and invalid certificates still raise errors.

| SystemState method | Return |
|---|---|
| `canister_metadata(agent, id, name)` | Binary bytes, or `nil` for proven absence |
| `subnet_metrics(agent, subnet_id)` | String-keyed integer counters, including total cycles |
| `api_boundary_nodes(agent, target)` | Array of node IDs, domains and IP addresses in string-keyed hashes |

## Send and receive bytes

**Since 1.2.** Continue the local counter example. Pass a binary
String directly. Use `encode_bytes` only when the service expects Candid.

```ruby
payload = IcAgent::Candid.encode_bytes([])
reply = agent.query_bytes(id, 'get', payload, timeout: 10)
p IcAgent::Candid.decode_bytes(reply).first.fetch('value')  # 1
```

For a binary write, use `agent.update_bytes(id, method, payload)`. The optional
fourth argument is the effective route. For opaque status recovery use
`agent.resume_update(route, request_id, bytes: true).wait`. Keep the original
binary ID. The legacy raw methods take a return type in position four and
the effective route in position five.

## Run bounded queries

`query_many` accepts arrays of positional `query_raw` arguments. Results
stay in input order even if requests finish out of order.

```ruby
requests = Array.new(2) { [id, 'get', IcAgent::Candid.encode([])] }
agent.query_many(requests, concurrency: 2, timeout: 30).each do |result|
  if result.error
    warn "Query #{result.index} failed with #{result.error.class}"
  else
    p result.value.first.fetch('value')
  end
end
```

**Since 1.2.** Single queries accept `timeout:` in seconds.
`query_raw`, `query_bytes` and `query_many` also accept a thread-safe
`cancelled:` predicate. A batch shares one deadline including queue time.
Cancellation is cooperative. An in-flight read can take until its timeout
to return. A cancelled query raises `TimeoutError` or records it on the
corresponding batch item.

## Use multiple gateways

**Since 1.2.** Configure HTTPS origins for one network. This example
configures the provider without opening a connection. Replace the
reserved example domains with your trusted gateways before use.

```ruby
require 'ic_agent'

routes = IcAgent::RouteProvider.new(%w[https://a.example https://b.example])
begin
  client = IcAgent::Client.new(transport: routes, read_retries: 1)
  reader = IcAgent::Agent.new(IcAgent::Identity.anonymous, client)
  # Use reader for your queries here.
ensure
  routes.close
end
```

Each origin has its own pool. A retryable read can move to another host
after a connection failure, HTTP 429 or HTTP 503. Writes have one attempt.
To refresh the list explicitly, call `routes.discover!(reader, target)`
inside the block using a trusted effective target on the same network.
Failed discovery restores the configured hosts and raises an error.

## Read an ICRC ledger

This function requires an ICRC-1 ledger canister and a principal as text.
It reads the default account's balance and the current fee without moving
funds.

```ruby
def ledger_snapshot(agent, ledger_id, owner)
  account = IcAgent::Standards::Account.new(owner)
  ledger = IcAgent::Standards::Ledger.new(agent, ledger_id)
  { balance: ledger.balance_of(account), fee: ledger.fee }
end
```

Keep amounts and fees in integer base units. A non-default subaccount
requires exactly 32 bytes. Inspect the ledger's result variant for business
errors even when the update is certified. See the [interface list](../README.md#canister-interfaces)
for allowances, archives, NFTs, management and governance support.

## Handle errors

| Error | What to do |
|---|---|
| `IcAgent::RejectError` | Inspect `source` and `reject_code`. Distinguish a query rejection, a non-replicated rejection and a certified rejection. |
| `IcAgent::VerificationError` | Stop. Check the trusted root, time, effective route and proof. Keep verification enabled. |
| `IcAgent::UnknownOutcomeError` | Preserve the original request ID and [recover status](#recover-an-update). |
| `IcAgent::TimeoutError` | Check the deadline and cancellation predicate. Inspect individual errors for a batch. |
| `IcAgent::TransportError` | Check connectivity and read retry limits. Rescue TimeoutError first because it inherits from TransportError. |
| `IcAgent::DecodeError` or `IcAgent::ProtocolError` | Check the DID, expected result type, endpoint and wire format. |

Use `IcAgent::Error` as the outer SDK error boundary after handling specific
cases. Log the error class and a safe correlation ID. Avoid logging complete
requests, signed envelopes, private keys or raw replies.

[Back to the README](../README.md) · [Migration notes](migration.md) ·
[Offline tests](../README.md#development-and-offline-tests)

## Timing events (1.3 release)

Pass the same thread-safe callable as `observer:` to Client and Agent.
For example, use `events = Queue.new` and `observer: events.method(:push)`.
The callback receives a frozen hash with `:phase`, monotonic `:seconds`
and `:completed`. Client emits http, submit and retry (backoff).
Agent emits queue, verify_query, verify_state and decode (query result).
Completion means the measured block returned, including HTTP error responses.
Callbacks run synchronously and should return immediately. StandardError
from an observer is ignored to preserve the original operation outcome.

## Management reads (1.3 release)

```ruby
management = IcAgent::Standards::Management.new(agent)
metrics = management.canister_metrics(id)
recent = management.fetch_canister_logs(id)
page = management.fetch_canister_logs(id, by_timestamp_nanos: start_ns...end_ns)
logs = management.each_canister_log(id, by_idx: 0...500, max_requests: 10)
created = IcAgent::SystemState.canister_creation_timestamp(agent, id)
deployed = IcAgent::SystemState.last_install_timestamp(agent, id)
```

Use an authorized Agent, a target canister ID and integer nanoseconds.
Log filters are half-open. Unfiltered reads can omit older entries.
Index iteration advances past the last returned index, tolerates overlapping
pages and raises ProtocolError on a stalled cursor or exhausted request limit.
Retained logs can have gaps. Authorization failures propagate to the caller.
An absent certified timestamp returns nil. Incomplete proofs raise
VerificationError. Last install includes snapshot restoration.

## Generate a client (1.3 release)

Run inside an application with the released gem installed. Choose a new
class name and a dedicated output directory. Generation replaces only
.rb and .rbs files carrying the matching generated class header. Back up and
move earlier files without the header before regenerating. Check mode only
compares the pair and exits nonzero on drift.

```sh
bundle exec ic-agent generate counter.did --name Counter --output lib/canisters
bundle exec ic-agent generate counter.did --name Counter --output lib/canisters --check
```

Load the Ruby file with `require_relative 'lib/canisters/counter'` and add
the output directory to the Steep signature paths. Use
`Counter.new(agent, id).get` for a counter with a get query. Results are
arrays like Actor results. Use `invoke('class')` for reserved names.
Recursive references and complex fields use conservative untyped annotations.
No DID or replacement schema is downloaded.

## P-256 user identities (1.3 release)

```ruby
identity = IcAgent::Identity.new('', 'p256') # temporary identity
public_key = identity.der_pubkey
external = IcAgent::ExternalIdentity.new(public_key) do |message|
  identity.sign(message).last # replace with a trusted signer
end
```

Import a private key with `IcAgent::Identity.from_pem(pem, password: password)`.
Use a named prime256v1 curve. External signers receive the message bytes
and must use ECDSA with SHA-256, returning a 64-byte compact signature.
The SDK verifies the result. Keep private inputs out of logs and source
control. A new key changes the sender. Preserve the original identity for
outstanding updates. This is independent of canister threshold services.

## Binary blobs and deployment (1.4 release)

To pass a
binary String without an intermediate byte array, explicitly select the
blob view. The wire type remains `vec nat8`.

```ruby
require 'ic_agent'

blob = IcAgent::Candid::BaseTypes.blob
wire = IcAgent::Candid.encode_bytes([{ type: blob, value: "abc".b }])
data = IcAgent::Candid.decode_bytes(wire, blob, blob_limit: 3).first.fetch('value')
raise unless data == "abc".b
```

The limit covers the sum of explicitly requested blob bytes in this decode,
including nested fields. It defaults to 16 MiB and cannot exceed that value.
Without a blob view you still get an array with the ordinary collection limit.

### Plan a deployment

Use a verified Agent with a controller identity and a trusted root.
Construct a new Deployment after changing the Agent configuration.
The following step only reads a local file. It checks the header, section
boundaries, import/export counts, gzip stream and size limits. The replica
performs full validation. Keep the file unchanged through execution.

```ruby
deployment = IcAgent::Deployment.new(agent, canister_id)
plan = deployment.plan('service.wasm', mode: :install)
puts plan.module_hash.unpack1('H*')
```

For an existing canister choose `mode: :upgrade`. Specify
`persistence: :keep` when required by the module's enhanced orthogonal
persistence. Review the module's upgrade instructions before choosing
`:replace`. Supply `store: store_id` to the constructor to use another
controlled canister on the same subnet. The client uploads missing chunks
sequentially and leaves the store intact. It hashes the original file,
including gzip framing when present.

### Execute and reconcile

The next step **writes to the network**. Use a disposable local canister
for testing. Supply your own durable receipt journal. The callback receives
a method symbol, sender text, effective route and binary request ID. Keep
the ID as bytes when resuming. A failing recorder can interrupt execution.

```ruby
result = deployment.execute(plan, arg: IcAgent::Candid.encode_bytes([])) do |method, sender, route, request_id|
  journal.record(method, sender, route, request_id)
end
puts result.history
```

A successful result includes the original installation ID, certified
module hash in hex and a history status of `:matched` or
`:args_hash_unavailable`. A failed post-install check can follow a
successful write. If the history query fails after installation, the SDK
raises VerificationError with the installation request ID. Recheck the
deployed state before deciding on further changes. For an uncertain write, **do not execute the plan again**.
Use the same identity and effective route. For example, for an installation
with no returned values, call `agent.resume_update(route, request_id, []).wait`.
Other operations use the return types from
`IcAgent::Interface.new('ic').signature(method)[2]`. If status is no longer
available, reconcile the journal and deployed state before a new decision.
A matching module hash alone cannot prove a particular upgrade ran.

### Resuming a chunk upload (1.4.1 release)

First reconcile the interrupted upload using its original request ID,
sender and store route. Confirm the returned chunk hash. Only continue
the plan if you know installation has not been submitted. If an installation
might already have been sent, reconcile that request instead.

With the default Agent, each new management `stored_chunks` call uses a
fresh nonce, even when its expiry is the same as the previous call.
If you configure a nonce factory, return a distinct binary value for each
new call. Status recovery uses the original ID and never resubmits the write.

### Snapshots

Use the management receipts explicitly. The following example stops a
disposable canister and leaves it stopped. Ensure outstanding callbacks
have finished and sufficient cycles are available before taking a snapshot.

```ruby
management = IcAgent::Standards::Management.new(agent)
target = { 'canister_id' => canister_id }
management.call(:stop_canister, target)
raise unless management.call(:canister_status, target).fetch('status').key?('stopped')
receipt = management.take_canister_snapshot(canister_id)
snapshot_id = receipt.wait.first.fetch('value').fetch('id')
snapshots = management.list_canister_snapshots(canister_id).wait.first.fetch('value')
raise unless snapshots.any? { |item| item.fetch('id') == snapshot_id }
```

Only after deciding to overwrite current state, call
`management.load_canister_snapshot(canister_id, snapshot_id).wait`. Verify
the certified module hash and service state before explicitly starting
the canister. A restore can replace memory and chunk storage. It cannot
undo external actions. Replacement with `replace: snapshot_id`, deletion
with `delete_canister_snapshot` and clearing storage with
`clear_chunk_store` are separate destructive choices. Each returns a
receipt. Retain its effective ID and request ID before waiting.

## Subnets, deployment and snapshot reads (1.5.0 release)

Use a configured Agent and the text principal of your canister. The lookup
checks root-signed ranges, including the boundaries of each interval.

```ruby
info = IcAgent::SystemState.subnet_for_canister(agent, canister_id)
puts info.id
details = IcAgent::SystemState.subnet_info(agent, info.id)
puts details.range_source
```

Each result includes the DER public key as binary bytes and inclusive pairs
of Principals. The timestamp_ns field describes the certificate proving
the ranges. A root-signed delegation can predate the subnet reply. Use the canister lookup
for routing. A subnet can attest its own ranges on a by-ID read
(`:subnet`), which does not establish root authority over those ranges.
Missing or incomplete proofs raise `IcAgent::VerificationError`. No subnet
cache is shared across calls.

The following deployment **writes to the network**. Use a disposable local
canister for testing. Start with a preflight plan and a durable journal
provided by your application.

```ruby
deployment = IcAgent::Deployment.new(agent, canister_id)
plan = deployment.plan('module.wasm')
result = deployment.execute(plan, timeout: 120, cancelled: -> { stopping? }) do |method, sender, route, request_id|
  journal.record(method, sender, route, request_id.unpack1('H*'))
end
```

The deadline starts at execute and includes rechecking the file. Cancellation
is cooperative. Before submission a timeout or cancellation raises
`IcAgent::TimeoutError`. After sending, keep the receipt or the request ID
from `IcAgent::UnknownOutcomeError`. Follow [update recovery](#recover-an-update)
with the recorded route and the same identity. Reconcile before resuming.
An interrupted local wait cannot undo an accepted write. A failing
cancellation callback raises an IcAgent::AgentError before submission.
While waiting, it raises IcAgent::UnknownOutcomeError with the original
request ID. The original exception class is available in cause_class.

Snapshot reads require controller permissions and use management **updates**.
For an existing snapshot ID (bytes or an array of octets), fetch metadata
and write the Wasm to a new binary file under your control.

```ruby
management = IcAgent::Standards::Management.new(agent)
metadata = management.read_canister_snapshot_metadata(canister_id, snapshot_id).wait
size = metadata.fetch(0).fetch('value').fetch('wasm_module_size')
File.open('snapshot.wasm', 'wbx', 0o600) do |io|
  management.download_snapshot(canister_id, snapshot_id, io: io, length: size)
end
```

The download helper accepts a positive length up to 100 MiB per call and
a chunk size up to 512 KiB. It writes sequentially at the current IO position.
Use `offset:` to select the source window and `kind:` to choose
`:wasm_module`, `:wasm_memory` or `:stable_memory`. Keep partial output
private and discard it on failure. No automatic retry occurs. For individual
receipts use `read_canister_snapshot_data(id, snapshot, offset: 0, length: n)`.
Its wait result contains a binary String at `dig(0, 'value', 'chunk')`.

## Calling applications in 1.6.0

Use the [runnable examples](../examples/README.md) from a matching checkout.
The built-in Agent sends binary Candid directly and still returns decoded values.
An Actor returns an array, while Interface unwraps a single return value.
Use a separate options object so a record can still have a field named timeout.

```ruby
# agent, id and did belong to your local counter.
options = IcAgent::CallOptions.new(timeout: 10, cancelled: -> { false })
counter = IcAgent::Actor.new(agent, id, did, options: options)
value, = counter.get
ledger = IcAgent::Interface.new('ICRC-1', options: options)
```

A fresh budget starts before argument encoding on each invocation. It excludes
DID discovery. Encoding and synchronous callbacks are not interruptible.
Cancellation is cooperative. The built-in pool checks cancellation while
queued and again before sending. A request already on the wire may finish
before the next check. Custom transports may not interrupt their queues.
If a cancellation callback fails while waiting for an accepted update,
UnknownOutcomeError carries the original request ID and exception class. Preserve the effective route and original ID after submission.
Resume status checks with the same identity. Never replay an uncertain write.
Generated clients accept the same constructor keyword after regeneration.

`IcAgent::SystemState.subnets(agent)` reads a complete list of subnet IDs from
the root subnet. `IcAgent::SystemState.subnet_type(agent, id)` performs a fresh
root read and returns a type string, or nil for proven absence. Pruned directory
labels, unsupported types and incomplete proofs raise VerificationError.
Use subnet_for_canister for a single target. Directory reads do not issue separate metrics queries. They accept up to
4 MiB per response, 131,072 CBOR items per layer and 4,096 directory entries.
A CBOR limit violation raises DecodeError.

To sample gateway latency, pass `strategy: :latency` to RouteProvider.new
with your trusted HTTPS origins. Successful requests update a moving average.
The provider samples alternatives periodically and retains the existing cooldown.
Round robin remains the default. Close the provider in an ensure block.

## AI applications

Run `node test/pocketic/examples.cjs ai/chat ai/tools` after
[local setup](../examples/README.md#local-network-and-simulated-ai).
These deterministic, non-streaming examples call a custom application using
updates. The application owns authorization, model selection and payment.
External ingress cannot attach cycles like an inter-canister call.
Do not assume direct access to the shared inference service.

The separate [upstream fixture](../test/fixtures/ai/llm.did) describes v1_chat.
A present optional vector uses two array layers. Use [] for absent and [[]]
for present but empty. A reply may include tool calls without text.
Keep history on the caller, validate tool names and arguments against a local
allowlist, and correlate results by ID. Keep prompts, replies and tool arguments
out of logs. A verified reply authenticates the application response, not the
factual accuracy of generated text.

## Working with 1.7.0

Use the frozen development bundle and the [PocketIC launcher](../examples/README.md).
These commands create disposable loopback instances. The import example writes
only to its own local canister.

### Async reads

Run `node test/pocketic/examples.cjs pocketic/async`. As in `query_raw`, the third
argument is Candid **hex**. Supply one pool per owner and close it in an ensure block.

```ruby
pool = IcAgent::QueryPool.new(concurrency: 4, capacity: 32)
begin
  options = IcAgent::CallOptions.new(timeout: 15)
  handle = agent.query_async(id, 'get', IcAgent::Candid.encode([]), pool: pool, options: options)
  result = handle.value(timeout: 5)
ensure
  handle&.cancel
  pool.close(timeout: 5)
end
```

The operation deadline includes queue time. A shorter wait timeout leaves the
operation running. Call `cancel` to stop waiting and request cancellation.
A full or closed queue raises `AgentError`. Cancellation cannot interrupt every
underlying transport. A false close result means a worker has yet to exit.
Retry close before disposing of the transport. Keep callbacks short and do not
wait on another task in the same pool. For writes use `submit_update`.

### Offline signed queries

Run `node test/pocketic/examples.cjs pocketic/signed`. The signer takes binary
arguments and returns a redacted `SignedQuery`. Its `to_bytes` is a sensitive
envelope. Do not log or commit it. Send the expected request ID separately
over a trusted channel. The receiving application must know the expected
sender, target, method and SHA-256 digest of the binary arguments.

```ruby
checked = receiver.inspect_signed_query(wire, canister_id: id, method_name: 'get',
  sender: owner, argument_hash: digest, request_id: request_id)
reply = receiver.query_signed(wire, canister_id: id, method_name: 'get',
  sender: owner, argument_hash: digest, request_id: request_id)
values = IcAgent::Candid.decode_bytes(reply)
```

Both methods recheck the signed fields. Digests and IDs are 32 binary bytes.
Use a regular canister with the same effective route. Management queries,
updates, anonymous signers and extra envelope fields are unsupported.
A receiver with an anonymous local identity can submit a signed query.
It must have query verification enabled and the correct pinned root.
The receiver fixes its client and trust settings before inspection. The remaining
signature lifetime also bounds the entire request, including pool waits and retries.
Use a fresh signature if the request or delegation expires.

### Snapshot import

Run `node test/pocketic/examples.cjs pocketic/import`. This requires controller
rights and enough cycles for the additional storage. Estimate the total footprint
from module, heap, stable memory and stored chunks before uploading. The example
uses an empty Wasm module. For a backup, use the value returned by
`read_canister_snapshot_metadata(id, snapshot).wait.first.fetch('value')`.

```ruby
snapshot_id = management.import_snapshot(id, metadata: metadata,
  sources: { wasm_module: module_io, wasm_memory: heap_io, stable_memory: stable_io,
             wasm_chunk: chunk_ios },
  checkpoint: private_path, chunk_size: 524_288)
```

Supply rewindable binary IOs. Omit zero-length sources. Each chunk IO must
match the corresponding metadata digest in inventory order. Use a new private
checkpoint path per import on a trusted local filesystem supporting locking and
atomic rename and directory fsync. A sync error stops dispatch. Preserve the checkpoint and its lock file across restarts.
Keep the input files immutable. The importer writes segment digests to a
temporary file. It records the source binding and pending request ID before
dispatch. A resumed call rechecks prior segments and polls a pending request
by ID. Confirmed writes are recorded before readback. If that read fails,
resume with the same checkpoint to repeat the read without resending the write.
A missing status or unconfirmed submission requires manual reconciliation.
Never delete the checkpoint to force a retry. An interrupted operation may
leave a partial snapshot consuming storage. Only load or delete it explicitly.

For individual receipts, use `upload_canister_snapshot_metadata(id, metadata)`
and `upload_canister_snapshot_data(id, snapshot, bytes, kind: :wasm_module, offset: 0)`.
These lower-level operations require the caller to track progress and reconcile
outstanding IDs. Data can only be written to snapshots created by metadata upload.

## Working with 1.9.0

The following examples use a configured, verifying mainnet agent. Constructing
the catalog reads the packaged snapshot. Calls to ledger, index and minter
methods can contact the network. Keep the mainnet root pinned. The network
selector picks a directory and does not change your client's endpoint or trust.

```ruby
catalog = IcAgent::PublicCanisters.new(agent, network: :ic)
asset = catalog.assets.fetch('ckUSDT', chain_id: 1)
account = IcAgent::Standards::Account.new(agent.get_principal.to_str)
units = asset.ledger.balance_of(account)
precision = asset.decimals
standards = asset.supported_standards
history = asset.index
page = history.transactions(account, limit: 20)
following = history.transactions(account, start: page.next_cursor) if page.next_cursor
bridge = catalog.bridges.for_asset(asset)
quote = bridge.preview_withdrawal(amount: 10**precision, recipient: ethereum_address)
```

Only the pinned IC mainnet catalog is supported. Use case-sensitive symbols.
ERC-20 entries require chain ID 1. Omit it for ckETH, ckBTC, ckDOGE, ckSOL,
ICP and TCYCLES. Unknown names raise `KeyError`. A mismatched chain raises
`ArgumentError`. Use integer base units and a 32-byte subaccount if needed.
The existing Standards ledger returned by `ledger` also has explicit write
methods. No bridge operation authorizes a transfer.

The Index checks its ledger before reading. Its exclusive cursor moves toward
older transactions. `each_transaction` raises on a stalled page or exhausted
page budget. Compare `synced_blocks` with your required height. History can
lag and does not prove settlement. ICP accepts an ICRC account and returns
legacy operations. Its Index does not list subaccounts.

| Category | Supported use |
| --- | --- |
| assets | Ledger balances, decimals, fees and Index history for 18 registered assets |
| bridges | BTC and DOGE UTXOs, ETH token mappings, SOL deposit status, fee previews |
| rpc | Bitcoin, EVM and Solana application proxy policies |
| system | CMC query reference, Registry and Internet Identity directory |
| governance | NNS proposal and SNS discovery query references |
| oracle | XRC proxy reference for an application that attaches cycles |
| ai | LLM proxy reference and local mock tools |

For the last five groups use e.g. `catalog.rpc.fetch(:evm)`. The optional
`methods` map describes selected methods only. A missing entry means directory
only. No calls are dispatched by these groups. An application proxy must enforce
a cycles budget, provider agreement, response size and deadline.

`withdrawal_status` accepts a ledger block index for BTC and DOGE and a
ckETH burn index for Ethereum. The result must match the selected asset
and the requested ID. ERC-20 limits exclude the ETH minimum withdrawal.
The ledger fee uses `ledger_fee_asset` and the gas estimate uses `fee_asset`. SOL withdrawal status requires an update and is
blocked. Use `deposit_status` for SOL. Results retain the DID variants.
A preview always has `executable: false`. It reports the ledger fee separately
from Minter estimates. Ethereum gas is priced in ckETH. The ERC-20 path
checks the Minter and orchestrator. Starting in 1.10, previews [check address
syntax](migration.md#1100-release) before any queries. They cannot establish
ownership, available funds, allowances or final costs. Never use a
preview as payment instructions. External deposits may require a separately
signed wallet transaction. No new bridge writes are provided.

### Typed updates and query batches

```ruby
pool = IcAgent::QueryPool.new(concurrency: 2, capacity: 8)
begin
  receipt = actor.submit_update(:increment)
  # Persist the binary request ID with the original sender, target and DID.
  values = receipt.wait_async(pool: pool).value
  rows = actor.query_many([[:get], [:get]], pool: pool)
  rows.each { |row| raise row.error if row.error }
ensure
  pool.close
end
```

Use a built-in Agent and an ordinary update on a non-management canister.
A wait returns the same array as a typed method. A zero timeout checks
cached terminal state without scheduling network I/O. Non-Candid replies
raise `DecodeError`. If the DID defines `submit_update`, the submission helper
is disabled to prevent an old method call from dispatching a different update.
Use `invoke` for the remote method. Local cancellation does not
cancel a submitted update. On an unknown outcome, keep the exception's request
ID. After a restart, reconstruct the original actor and use
`actor.resume_update(:increment, request_id: original_id).wait` only.
The method selects the decoder. The ID alone cannot reconstruct the sender,
method or DID. Never resubmit an uncertain update.
A batch validates and encodes all requests before dispatch. It accepts queries
and composite queries only. Inspect each result's index, value and error.
Saturation or closure can fail individual slots. Keep input sizes bounded.


## Working with 1.8.0

The signed APIs support
ordinary canisters and authenticated identities. Keep the signing key offline.
Pass signed bytes through a private channel and derive the expected fields from
a trusted approval record. Never log envelopes, even when debugging errors.

### Sign, inspect and submit once

In this example, `id` is a canister text ID, `signer` is an offline Agent and
`relay` is an Agent with the correct pinned root. The relay needs no signing key.
Use a private, durable directory on a filesystem supporting exclusive creation
and directory fsync. Allocate one stable filename per approved operation.

```ruby
args = IcAgent::Candid.encode_bytes([])
call = signer.sign_update(id, 'increment', args)
expected = { sender: signer.get_principal.to_str, canister_id: id,
             method_name: 'increment', argument_hash: Digest::SHA256.digest(args),
             request_id: call.request_id }
path = File.join(private_directory, 'approved-increment.json')
relay.inspect_signed_update(call.to_bytes, **expected)
result = relay.submit_signed_update(call.to_bytes, checkpoint: path, **expected)
reply = result.reply
```

The default update nonce is random. Keep the approved request ID. Signing again
can produce a different operation. A binary reply is certified. A nil reply or
an uncertain transport outcome requires a status read. A reserved file proves
only that local dispatch was reserved. A crash before transmission can also
leave a record. Exclusive creation protects the same pathname only. Do not
delete the record, switch filenames or repeat a write to resolve uncertainty.
Treat a damaged record as a manual reconciliation case. On a reservation
conflict, read the existing checkpoint for the original request ID. The
unsent call's ID is deliberately omitted from the reservation error.

### Recover without a write

```ruby
binding_fields = relay.signed_status_options(path)
read = signer.sign_request_status(id, binding_fields.fetch(:request_id))
reply = relay.wait_signed(read.to_bytes, **binding_fields, timeout: 20)
value = IcAgent::Candid.decode_bytes(reply)
```

Use trusted local records only. The IC signs the update ID in the status path.
The effective route comes from the original operation and is not signed into
the read envelope. Supply it from the same record. The relay checks the root
digest again before reading. The status envelope has its own request ID.
After expiry, sign a new **status read** with the original sender. Keep the
original update ID. For a single read, use `request_status_signed` with the same
arguments. It returns a status and verified certificate. A nil status means
proven absence at that point in time. An incomplete proof raises
`VerificationError`. Neither authorizes a resend. A certified rejection raises
`RejectError` while waiting. A lost terminal result, local cancellation or
deadline can raise `UnknownOutcomeError`.

### Run typed queries

```ruby
pool = IcAgent::QueryPool.new(concurrency: 2, capacity: 8)
begin
  actor = IcAgent::Actor.new(agent, id, 'service : { get : () -> (nat) query }')
  handle = actor.query_async(:get, pool: pool, options: IcAgent::CallOptions.new(timeout: 10))
  values = handle.value(timeout: 5)
ensure
  raise 'Pool still active' unless pool.close
end
```

Generated clients expose the same helper. Use the built-in Agent with its
original `query_raw` implementation for typed async calls. The result matches synchronous
`invoke`. Encoding captures values before enqueueing. Execution time includes
queueing. A short caller wait does not cancel the handle. Use `handle.cancel`
to stop waiting for a read. Updates are rejected by the query helper.

Pass an optional `observer:` callback to Agent, Client and PersistentTransport
to measure their respective phases. The `http` interval can include `pool_wait`
and `connect`. An `auth_read` interval can contain HTTP. Do not sum nested
intervals. Events contain only phase, elapsed seconds and completion flag.

## Working with 1.10.0

The snippets below
assume an existing Agent, an explicit DID and a trusted application store.

### Verify recent blocks

```ruby
directory = IcAgent::PublicCanisters.new(agent, network: :ic)
asset = directory.assets.fetch('ckUSDT', chain_id: 1)
rows = asset.ledger.certified_blocks(count: 3, requests: 10, bytes: 4_194_304)
rows.each { |height, block| puts height }
```

This experimental reader checks the tip certificate, witness and parent hashes
before returning a frozen array in ascending order. It uses an anonymous copy
of a built-in Agent with query verification enabled and retains the configured
root. The count is 1–1,000, the request budget is 2–1,000 logical queries
including the tip, and the byte budget is one byte to 16 MiB.
The latter counts aggregate Candid replies before decoding, after HTTP receipt.
Transport retries and authentication state reads can add HTTP requests.
A missing proof or broken chain raises an SDK error. Interpret the block fields
using the ledger's own schema. Index history and external settlement require
separate checks. Try [two local archives](../examples/pocketic/certified_transactions.rb).

### Recover a typed update after restart

```ruby
# Obtain a dedicated, stable 32-byte random key from a secret store.
begin
  receipt = actor.submit_update(:increment)
  token = receipt.recovery_record(key: recovery_key)
rescue IcAgent::UnknownOutcomeError => error
  token = error.recovery_record(key: recovery_key)
end
store.save(operation_id, token)
# In a worker using the original sender, root, target and exact DID bytes
receipt = actor.restore_update(:increment, record: store.fetch(operation_id), key: recovery_key)
result = receipt.wait(timeout: 15)
```

The versioned token contains a request ID and HMAC. It authenticates context
without encrypting the ID. Protect stored records, bind each record to its
business operation and keep the key outside job arguments. Two valid records
for the same context can be swapped by a compromised store. This example
cannot cover a crash between transmission and storage. Use the existing
pre-signed submission workflow when the ID must be durable before sending.
Only typed submissions and their unknown-outcome exceptions carry export
context. Raw IDs still use `resume_update`. A restored receipt polls status,
so save terminal results before the network forgets them. Never resubmit
based on a timeout. See [the worker](../examples/rails/resume_update_job.rb).

### Read public services and prepare proxy inputs

```ruby
proposal = directory.proposal_info(123)
quote = directory.exchange_rate_request(base: 'ICP', quote: 'USD', max_cycles: 100_000_000)
logs = directory.evm_logs_request(address: contract, from: 100, to: 109, max_cycles: 100_000_000)
```

The NNS query returns a proposal or nil. The other calls only encode inputs
for a cryptocurrency/fiat pair or Ethereum mainnet logs over at most 500
blocks. The application proxy must validate the canister, method, arguments
and authorization, enforce the cycle cap, and handle errors and inconsistent
providers. The cap is metadata, separate from the Candid bytes. No paid
request is sent. See [examples](../examples/README.md#new-in-1100).

## Working with 1.11.0

The [offline examples](../examples/README.md)
use synthetic replies. Replace the adapter with a trusted Agent only when you
intend to contact the configured network.

### Read Bitcoin and governance data

```ruby
public_ic = IcAgent::PublicCanisters.new(agent, network: :ic)
btc = public_ic.bitcoin(network: :mainnet)
satoshis = btc.balance(address: address, min_confirmations: 6)
outputs = btc.utxos(address: address, min_confirmations: 6, max_pages: 4, max_items: 1000)
page = public_ic.proposals(limit: 10, statuses: [1])
instances = public_ic.deployed_snses
rate = public_ic.certified_icp_rate(max_age: 3600)
```

Use a Bitcoin mainnet address. Each UTXO contains an outpoint, integer value
and height. Repeated outpoints, changed tips and exhausted budgets fail the
entire read. Bitcoin queries are observations from the Bitcoin canister.
They do not prove settlement or change a ckBTC balance. For the next NNS page
use the last proposal's ID as the exclusive `before:` cursor. The CMC rate
uses 10,000ths of an XDR per ICP. Its certificate and rate timestamp are
checked separately.

### Resume verified ledger history

```ruby
ledger = public_ic.assets.fetch('ckBTC').ledger
rows, next_position = ledger.certified_since(saved_position, count: 100)
```

Pass nil on first use. The experimental method reads the most recent
`count` blocks (1 to 1,000), verifies the entire suffix and returns rows
strictly after the supplied position. Commit the rows and position together.
If the position is absent or its hash differs, stop synchronization and
reconcile. Never silently jump over missing history.

### Verify an HTTP asset

```ruby
asset = IcAgent::HttpCertification.verify_get(
  path: '/hello', status: status, headers: header_pairs, body: bytes,
  canister_id: expected_canister
)
asset.body
```

Only use this experimental method for a bodyless GET with no query string.
Supply the exact path and raw response body, with no decompression, redirect
or path rewriting. Pass header pairs so duplicate fields can be detected.
The accepted V2 expression is `IcAgent::HttpCertification::EXPRESSION`.
It binds the GET, status, Content-Type and body to an exact path. Only the
returned status, content_type and body are verified. Unsupported expressions,
wildcards, unsupported header formats and invalid certificates raise
`VerificationError`. Do not fall back to the unverified response.

### Prepare a proxy request

```ruby
plan = public_ic.evm_receipt_request(hash: transaction_hash, max_cycles: budget)
sol = public_ic.solana_balance_request(address: public_key, max_cycles: budget)
fees = public_ic.bitcoin_fees_request(max_cycles: budget)
```

These plans contain the destination, method, raw Candid input and an integer
cycle cap. They never dispatch. Your application canister must enforce the
destination, method, authorization and charge limit. Use
`public_ic.decode_proxy(plan, reply_bytes)` for raw remote Candid results.
Inspect Err and Inconsistent variants before using any data. Decoding does
not establish origin or prove a fee was charged.

Management plans use `management.proxy_request(:subnet_metrics,
{ 'subnet_id' => subnet_id }, max_cycles: budget)` and
`management.decode_proxy(plan, reply_bytes)`. Use the full DID argument record
for HTTP outcalls and ECDSA. Classic HTTP plans require pricing_version [2].
These subnet metrics are distinct from the certified state tree metrics.

### Validate an AI tool response

```ruby
ai = IcAgent::AI::Client.new(public_ic, tools: { 'weather' => ['city'] })
plan = ai.chat(model: model, messages: [{ 'user' => { 'content' => question } }],
               max_cycles: budget)
deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
# After your own proxy returns raw bytes and independently measured usage
message = ai.decode(plan, reply_bytes, spent_cycles: charged, deadline: deadline)
```

Use the same client and original plan for decoding. Select a model supported
by the proxy. Each listed string argument is required. Treat tool output as
untrusted text. Do not automatically execute it. For another turn, append
the assistant message and a tool message containing the matching tool_call_id
and approved text content. Budget every turn separately.

### Wait for asynchronous reads

```ruby
handles = targets.map { |id| agent.query_async(id, 'get', '4449444c0000', pool: pool) }
IcAgent::QueryPool.each_completed(handles, timeout: 5) do |index, handle|
  consume(targets[index], handle.value)
end
```

Use distinct handles. Already finished handles are reported in input order.
`wait_any` returns an index and handle or nil for empty input. `wait_all`
returns handles in input order. Calling value raises that handle's error.
A wait timeout leaves work running. Use `cancel_all` explicitly and inspect
`pool.stats` before closing. Updates still require the original receipt.
See [the restart integration](../test/rails_restart.rb) for a two-process
Rails example with simulated replica replies.

### Write a large binary argument to a file

Use `File.open(path, 'wb') { |io| IcAgent::Candid.write_blob(io, payload.b) }`
to write one DIDL vec nat8 argument without allocating a second complete
message. The method returns the byte count. A short write raises IOError
and can leave a partial file. Use a temporary file and rename it on success.
Agent signing still takes the complete argument bytes.

## Working with 1.12.0

Install version 1.12.0 and `require 'ic_agent'`. The examples below assume
a verified Agent named `agent`, an application-selected Internet Computer
network and IDs from trusted configuration. [Run 57 examples offline](../examples/README.md#offline)
before trying network calls. See the [production guide](production-guide.md)
for trust boundaries and recovery.

### Verify an asset and plan local changes

```ruby
gateway = IcAgent::HttpGateway.new(agent, canister_id: asset_canister_id)
page = gateway.get('/help?lang=en', accept: 'text/plain', timeout: 5,
                   max_calls: 8, max_bytes: 512 * 1024)
raise 'unexpected response' unless page.status == 200 && page.content_type == 'text/plain'
bytes = page.body
```

The server must certify this exact profile. For an ordinary path like
`/index.html`, omit both the query and Accept. Use a trusted manifest mapping
absolute asset paths to lowercase SHA-256 strings. The following preview
does no network I/O. Only pass confirmations from your own journal for
the same destination, batch, path, digest and chunk size.

```ruby
assets = IcAgent::CertifiedAssets
plan = assets.diff('public', manifest: manifest)
plan.chunks.each do |path, file|
  pending = assets.missing_chunks(plan, path, sha256: file.fetch(:sha256),
                                  size: file.fetch(:size), confirmed: [])
  puts [path, pending.first].inspect
end
```

### Read a portfolio and consume verified history

```ruby
directory = IcAgent::PublicCanisters.new(agent, network: :ic)
portfolio = IcAgent::Portfolio.new(directory)
selected = [directory.assets.fetch('ICP'), directory.assets.fetch('ckBTC')]
portfolio.capabilities(assets: selected).each { |row| p [row.index, row.details, row.error] }
owner = IcAgent::Standards::Account.new(owner_id)
portfolio.balances(account: owner, assets: selected, concurrency: 2).each do |row|
  p [row.index, row.amount, row.error]
end
```

Each amount uses that ledger's integer units. Check each error before
calculating totals. A missing amount cannot be counted as zero.

```ruby
ledger = IcAgent::Standards::Ledger.new(agent, ledger_id)
ledger.sync_verified(saved_checkpoint, network: 'ic', page_size: 100) do |block, point|
  store.transaction do
    store.import_once(block, point)
    store.save_checkpoint(point)
  end
end
```

Supply your own transactional store. Start with nil only when genesis to tip
fits the budget. The default limit is 10,000 blocks including the saved block,
16 MiB and 200 requests. Verification buffers the suffix. A larger gap needs
a separately trusted checkpoint or explicit budget review. See the
[Rails job](../examples/rails/import_block_job.rb) for concurrent workers.

### Control model calls and inspect a service

```ruby
client = IcAgent::AI::Client.new(directory)
session = IcAgent::AI::Session.new(client, model: 'llama3.1:8b',
                                   max_cycles: 100, max_turns: 2, timeout: 30)
plan = session.prompt('Summarize the proposal', max_cycles: 30)
raise unless session.remaining == 70
session.cancel
```

These are illustrative budgets. A plan reserves cycles locally. Your proxy
must enforce its own limits. Cancellation prevents new turns and cannot
undo a submitted call. Keep one owner per session and review tool requests
outside the model. For local inspection use the following commands.

```sh
bundle exec ic-agent did check service.did
bundle exec ic-agent did diff old.did new.did
bundle exec ic-agent assets diff public manifest.json
```

DID checks report wire type encodings and call modes. Review changed methods
for compatibility in both directions before regenerating clients.

## Working with 1.13.0

These interfaces are available from the development checkout. See the
[migration notes](migration.md#upgrading-from-1120) before changing a service.

### Read an inventory and verify a file

Use the exact DID bytes from a trusted deployment record. The selector
compares them with the packaged interfaces. It rejects unknown revisions.
Alternatively, configure `:legacy` or `:static_site` explicitly.

```ruby
profile = IcAgent::CertifiedAssets::Inventory.profile_for(trusted_did)
inventory = IcAgent::CertifiedAssets::Inventory.new(
  agent, canister_id: site_id, profile: profile
)
version = inventory.version
rows = inventory.entries(max_pages: 32, max_items: 10_000)
rules = inventory.redirects if profile == :static_site
```

The anonymous, signature-verified queries read a version and advisory data.
The inventory is paginated and can change during traversal. Never use it as
proof of file contents or as permission to delete files. Confirm the deployed
version against your own release records. The legacy interface uses numeric
offsets. Static sites continue after the previous key. Both need an empty
last page. A scan allows 16 MiB of Candid replies within 30 seconds.

For the [static-site 1.1.0 interface](https://github.com/dfinity/certified-assets/blob/v1.1.0/certified-assets.did),
request a public identity-encoded resource by its exact path.

```ruby
gateway = IcAgent::HttpGateway.new(agent, canister_id: site_id)
body = gateway.download_site('/docs/', max_bytes: 8 << 20, max_calls: 32, timeout: 30)
```

This profile verifies the exact path and the certified response. It does
not authenticate arbitrary request headers or input parameters. It requires
a certified content type and SHA-256 ETag. A 206 response must certify
Content-Range. All pieces must agree on the representation and cover the
entire object. Bytes are returned in memory only after the final hash check.
The maximum configurable file size is 64 MiB. Unsupported expressions,
compressed representations, callbacks, redirects, HEAD and conditional
requests are outside this profile. Never retry a failed proof under another profile.

For local planning use `CertifiedAssets.diff(directory, manifest: trusted_hashes)`.
The manifest maps paths to lowercase SHA-256 hex strings. To check an
application-authenticated journal use `CertifiedAssets.resume_plan(plan, key,
network: network, canister_id: site_id, batch: batch, journal: journal)`.
Its string keys are network, canister, batch, key, sha256, chunk_size and
confirmed. The result enumerates missing indices. Neither operation writes.

### Replay verified Ledger history

```ruby
ledger.sync_verified(checkpoint, network: 'ic', storage: :temporary_file,
                     page_size: 100, max_blocks: 10_000, requests: 250) do |block, position|
  repository.transaction do
    repository.save_block(block)
    repository.save_checkpoint(position)
  end
end
```

Here `repository` is your transactional store. Start with a nil checkpoint.
Temporary storage is anonymous, capped at eight times the input byte budget
and released on exit. Reserve disk space and protect the temporary directory.
The SDK verifies the chain before calling the block, rechecks each record
on read and keeps the checkpoint format unchanged. Stop and reconcile a fork.
Never change the network name or trusted root to make a checkpoint fit.

Treat inventory keys as opaque remote text (1–4096 bytes). Never join a
remote key onto a local directory without validating the local path.
Bitcoin snapshots freeze their address and nested records. The existing
`utxos` method continues to return mutable records.

### Monitor and gather queries

```ruby
metrics = IcAgent::Metrics.new
client = IcAgent::Client.new(observer: metrics)
agent = IcAgent::Agent.new(identity, client, observer: metrics)
pool = IcAgent::QueryPool.new(concurrency: 4, capacity: 32)
begin
  tasks = ids.map { |id| agent.query_async(id, 'get', '4449444c0000', pool: pool) }
  results = IcAgent::QueryPool.gather(tasks, timeout: 5)
ensure
  pool.close
end
summary = metrics.snapshot
```

Each outcome has an index and either a value or an error. The single
deadline bounds waiting. Outstanding work may continue until cancelled.
A local cancellation does not cancel an on-chain update. Keep the original
request ID. Metrics provide counts, failures, total seconds and maximum
duration per phase. Durations may overlap. Do not add nested phases.
Export these fixed fields to your own monitoring system without arguments.

### Inspect public services

Use `directory.bitcoin(network: :mainnet).snapshot(address: address)` to
retain a tip with a UTXO set. `IcAgent::PublicCanisters::Bitcoin.changes(old, current)`
reports observed changes. A higher tip alone cannot establish ancestry.
Read NNS pages with `directory.each_proposal(max_pages: 5, limit: 20)`.

```ruby
plan = directory.evm_fee_history_request(number: block, count: 10,
                                         percentiles: [25, 75], max_cycles: cap)
# Your authorized proxy supplies the Candid reply.
outcome = directory.rpc_result(plan, reply_bytes)
```

Keep `:inconsistent` provider results and `:error` replies separate from
`:ok`. The same adapter handles Solana account and slot plans. The
`exchange_rate_result(plan, reply_bytes, max_age: 120)` adapter checks the
requested asset pair and time window of a successful XRC quote. Preserve
upstream errors. Decoding cannot prove origin, payment or settlement.

### Keep approval and model output separate

Use `delegated.remaining_ns` for display only. The SDK checks delegation
at signing. `call.approve(timeout: 60) { |preview| review_exact_call(preview) }`
requires an explicit true decision by your application. Compare the sender,
target, method and SHA-256 of independently inspected arguments. The returned
object allows a single `request(permissions)` or can be closed unused.
Hand the request to your separately authenticated wallet channel. A consent
message does not authorize submission.

For a tool-free message, `IcAgent::AI.structured_output(message, schema:
{ 'total' => :integer })` checks exact keys and scalar types. Supported
types are integer, string and boolean. A session awaiting tool results accepts
`session.tool_results('call-id' => 'application-supplied result')` once for
the complete set of outstanding IDs. Prompt text and tool results count
against the context budget after UTF-8 conversion. Invalid tool text raises
`ArgumentError` and can be corrected before the next prompt. Check every input before acting. No tool
is dispatched by the SDK. Require separate approval for all side effects.

### Detect interface drift in CI

```sh
ic-agent did diff old.did current.did --fail-on-change
ic-agent generate current.did --class LedgerClient --output generated --rbs
ic-agent generate current.did --class LedgerClient --output generated --check
```

The diff flag exits with status 1 on structural changes. Review the JSON
before regenerating. Both generation commands check the same Ruby/RBS pair.

## Working with 1.14.0

Use the [development examples](../examples/README.md#new-in-1140) with
Ruby 3.4 or later. Existing Agent constructors still work.

### Bound transport and call lifetimes

```ruby
require "ic_agent"
metrics = IcAgent::Metrics.new
policy = IcAgent::AgentConfig.new(max_concurrency: 8, per_origin: 2,
  query_timeout: 10, update_timeout: 60, read_retries: 1,
  delegation_age: 86_400, observer: metrics)

policy.open(IcAgent::Identity.anonymous, origins: ["https://ic0.app"]) do |agent|
  raise unless agent.verify_query_signatures?
  # Finish work using this agent before leaving the block.
end
metrics.snapshot
```

Limits apply to HTTP exchanges. The block closes the route provider on
return or exception. Timeouts and delegation age are in seconds. The
maximum delegation age is 14 days. The policy covers Agent certificate
checks, signing with certified identities, signed-envelope inspection
and HTTP gateway reads. Typed calls charge encoding to the deadline.
Async query and batch budgets include queue time. An explicit call timeout takes precedence.
Receipt waits have their own deadline. Keep the pinned root for mainnet.
Metrics report aggregate phase times only. Nested phases overlap.

### Verify assets before writing

```ruby
inventory = IcAgent::CertifiedAssets::Inventory.discover(agent,
  canister_id: site_id, module_sha256: trusted_module_hex)
plan = inventory.plan_sync(directory, manifest: trusted_identity_hashes)
gateway = IcAgent::HttpGateway.new(agent, canister_id: site_id)
bytes_written = gateway.download_to("/docs/", io: destination,
  max_calls: 8, max_bytes: 4 << 20, timeout: 15)
```

Discovery verifies the module and DID in one certified state read.
Supply an independently trusted map from exact paths to lowercase SHA-256
hex strings. A listing can veto the plan. No upload or deletion occurs.
Use the static-site profile for this download. The SDK buffers the
bounded file, verifies each range and the full digest, then calls
`write`. A short write raises IOError and may leave partial output.
Use a temporary destination and rename it on success for atomic replacement.

### Read accounts and estimate costs

```ruby
account = IcAgent::AI::Account.new(authenticated_agent)
balance = account.profile.fetch("balance")
keys = account.api_keys
grants = account.granted_allowances

directory = IcAgent::PublicCanisters.new(authenticated_agent, network: :ic)
providers = directory.rpc_providers(:solana)
plan = directory.solana_slot_request(max_cycles: 1_000_000)
estimate = directory.rpc_cost(plan)
bridge = directory.bridges.for_asset(directory.assets.fetch("ckBTC"))
state = bridge.transfer_status(operation: :withdrawal, block_index: ledger_index)
```

The account requires verified queries and a stable, non-anonymous
principal. Keep returned metadata private. An absent expiry yields nil
for `expired`. No key creation, grant or spending is performed.
Cost queries return `:cycles` and `:within_budget` or `:error`. Provider
lists and Minter states provide no proof of settlement. Use
`PublicCanisters.test_deployment(:bitcoin_testnet4)` or
`PublicCanisters.test_deployment(:ethereum_sepolia)` for explicit test
references. Never resolve a payment address by ticker.

For ckETH and ckERC20 withdrawals, pass the ckETH burn index as
`block_index`. The result distinguishes the token's `:ledger` from
the ckETH `:id_ledger` where the withdrawal ID originates. For ckSOL
deposits, pass the Minter deposit ID. Its `:id_kind` is `:deposit_id`
and `:id_ledger` is nil.

### Generated clients and approvals

For a DID with a query named read and update named save, the generated
client offers `async_read(pool: pool)` and `submit_save(value)` when those
names are free. A real DID method wins a collision. Use the generic
`query_async` or `submit_update` in that case. If the DID itself defines `submit_update`, the SDK refuses
generic submission and omits all generated submission helpers. Use
`invoke` for the remote method. A queued query can be
cancelled. Persist the update receipt securely, use `wait_async` for
completion, and resume or restore it on the same actor after interruption.
A local timeout after submission leaves the outcome unknown. Never send
the update again just because the wait expired.

Use `SignerCall#call_permitted?` to inspect a matching permissions reply.
The application must still approve the exact preview. Close an unused
approval on session end or revocation. Even a denied request consumes it.
Read optional `http_status` and `phase` from SDK errors and `error_code`
from RejectError. Do not log full exceptions, payloads or envelopes.

See [Schnorr](../examples/offline/schnorr_public_plan.rb) and
[VetKD](../examples/offline/vetkd_public_plan.rb) for Management proxy
plans. Provide binary derivation components or context and a positive
cycle ceiling. Use the typed builders for these two methods. The generic
proxy builder rejects them. Explicit targets must be opaque canister
principals. Check subnet key availability independently. Decode an
authorized proxy reply with `decode_proxy(plan, bytes)`. No signature,
key derivation or paid call is submitted by a plan.

## Working with 1.15.0

### Limit a response before decoding

```ruby
config = IcAgent::AgentConfig.new(max_response_bytes: 8 << 20)
config.open(identity) do |agent|
  # Call your actors here. The pool closes when this block exits.
end
```

The default limit is nil for compatibility. The built-in transports count
bytes delivered by Net::HTTP, including inflated gzip data. This bounds
the accumulated body per exchange. Keep separate aggregate, time and
decoder budgets. A custom transport must implement its own limit. With a
non-streaming injected Faraday adapter the check happens after buffering.
Reads raise `IcAgent::ResponseLimitError`. An oversized update response
can follow a successful submission. Reconcile its original request ID.

### Recover a typed update across processes

Prepare a private directory (0700) on a local filesystem supporting hard
links, advisory locks and fsync. Use a stable, unique business operation
ID, a dedicated 32-byte secret from your key store and an explicit network.
Keep the directory and secret outside the project.

```ruby
store = IcAgent::FileRecovery.new(
  directory: private_dir, operation: order_id, network: 'ic', key: recovery_key
)
receipt = actor.submit_update(:put, 7, recovery_store: store)
```

On restart, rebuild the same actor and store, then reconcile separately.

```ruby
store.reconcile(actor, :put, clear: true) do |pending|
  values = pending.wait(timeout: 30)
  commit_result_once(order_id, values) # application transaction
end
```

The file contains a request ID and authenticator. Its existence alone
cannot establish dispatch. A crash before transmission can leave an
unresolved record. Never auto-resubmit. If cancellation or expiry interrupts
persistence before dispatch, inspect the timeout's `request_id` and
`phase == :before_submit`. FileRecovery attempts to remove only its own
unsent file. Check for a surviving file and cleanup errors (`cause_class`).
Custom stores own their cleanup. Never infer a safe retry from a timeout. The default `clear: false` keeps
the file. Only use `clear: true` if your block raises until a terminal result
has been committed. Removing the file permits reuse of the name. Retain
your own durable idempotency record. A custom store implements
`persist(context, request_id)` and must raise if persistence fails.
Keep request identifiers and recovery material out of logs.

### Verify large site downloads

```ruby
gateway.download_to('/downloads/data.bin', io: destination,
                    storage: :tempfile, max_bytes: 64 << 20, max_calls: 64)
```

The optional temporary file holds verified ranges until the complete hash
matches. Only then does copying to the destination begin. Write to a
temporary destination and rename after success if a partial destination
write would be harmful. Alternatively, use `gateway.download_file(path, destination: target)`
for atomic publication in a trusted, application-controlled directory on a
local filesystem. The SDK checks the staged length and SHA-256 before
delivery. Prevent other writers from replacing paths during publication. An existing file requires
explicit `overwrite: true`. The default for `download_to` remains `:memory`.

### Discover capabilities

```ruby
standards = IcAgent::Standards.discover(agent, canister_id)
grant_message = signer_call.request_permissions
```

Treat ICRC-10 metadata as advisory. Never follow its URLs automatically.
Bind the ICRC-25 exchange to the expected wallet and origin in your app.
After permission is granted, request fresh permissions with
`signer_call.permissions`. Only the latest query ID is valid. Requesting a grant
invalidates it. Building a call consumes it even across distinct approvals.
Approval is still required for the exact action.
Close pending approvals on disconnect. No wallet transport is installed.

### Suspend an AI session

```ruby
directory = IcAgent::PublicCanisters.new(agent, network: :ic)
client = IcAgent::AI::Client.new(directory, models: { model => [:chat, :structured] })
session = IcAgent::AI::Session.new(client, model: model, max_cycles: 100, max_turns: 3)
context = { agent: agent, key: session_key, revision: revision }
snapshot = session.export_state(**context)
resumed = IcAgent::AI::Session.restore(client, snapshot: snapshot, model: model,
                                       max_cycles: 100, **context)
```

Use a verified non-anonymous agent and an independent 32-byte secret.
The application supplies model capabilities. Export closes the session
and refuses pending replies and unfinished tools. Snapshots authenticate
plaintext conversation history. Protect them as sensitive data. Store and
consume each unique revision transactionally to prevent rollback or replay.
The caller's ceiling cannot be lower than the saved remaining budget.
Restoring does not extend expiry. Enforce spending at the application proxy.

Use `schema: { 'items' => [{ 'name' => :string }] }` for a bounded list
of records with `IcAgent::AI.structured_output`. Validate all tool arguments
and independently authorize every side effect.
