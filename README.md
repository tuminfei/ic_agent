# ic_agent

A Ruby client for the Internet Computer (IC). Encode Candid arguments, bind
a canister's DID to an Actor, sign requests and verify certified responses.

[**SDK usage guide**](docs/sdk-guide.md) · [API reference](https://tuminfei.github.io/ic_agent/) · [Examples](examples/README.md) · [Installation](#installation) · [Offline quick start](#offline-quick-start) ·
[IC compatibility](#ic-compatibility) · [Migration](docs/migration.md) ·
[Performance](#performance-report) · [Tests](#development-and-offline-tests) · [MIT license](LICENSE.txt)

## 1.15.0 development

The [SDK guide](docs/sdk-guide.md#working-with-1150) covers bounded HTTP
reads, durable update recovery, verified temporary downloads, wallet
discovery and AI sessions. See the [plan](docs/roadmap-1.15.md),
[development measurements](docs/v1.15-evidence.md) and
[120 examples](examples/README.md). Use a checkout until publication.

## 1.14.0 release

Try the [new SDK features](docs/sdk-guide.md#working-with-1140), including
scoped Agent configuration, verified static-site downloads, typed async
helpers, AI account reads and public-key plans. See the
[15 tasks](docs/roadmap-1.14.md), [local evidence](docs/v1.14-evidence.md)
and the [examples](examples/README.md).

## 1.13.0 release

The [SDK guide](docs/sdk-guide.md#working-with-1130) covers static
sites, certified Ledger replay, wallet approvals, RPC plans and metrics.
See the [20 tasks](docs/roadmap-1.13.md), [local results](docs/v1.13-evidence.md)
and [90 examples](https://github.com/tuminfei/ic_agent/tree/v1.13.0/examples).

## 1.12.0 release

Try the [new APIs](docs/sdk-guide.md#working-with-1120) in version 1.12.0.
The [70 release examples](https://github.com/tuminfei/ic_agent/tree/v1.12.0/examples) cover offline use and local PocketIC.
Read the [production guide](docs/production-guide.md) before testing certified
identities, streaming responses or ledger recovery. Track
[scope](docs/roadmap-1.12.md) and [validation](docs/v1.12-evidence.md).
See [installation](#installation) for the gem and Docker image.

## 1.11.0 release

Explore [Bitcoin reads, certified data and proxy plans](docs/sdk-guide.md#working-with-1110)
in the [50 examples](https://github.com/tuminfei/ic_agent/blob/v1.11.0/examples/README.md). See [local validation](docs/v1.11-evidence.md)
for experiment boundaries. Native query latency remains under [review](https://github.com/tuminfei/ic_agent/issues/97).

## 1.10.0 release

[Verify recent ledger blocks and restore typed updates](docs/sdk-guide.md#working-with-1100)
with ic_agent 1.10.0. Try the [35 examples](https://github.com/tuminfei/ic_agent/blob/v1.10.0/examples/README.md).
The [validation notes](docs/v1.10-evidence.md) distinguish synthetic fixtures,
PocketIC and performance experiments. No cross-chain withdrawals are enabled.

## 1.9.0 release

Explore the [classified public canisters](docs/sdk-guide.md#working-with-190),
typed update recovery and bounded batches in the [25 examples](https://github.com/tuminfei/ic_agent/blob/v1.9.0/examples/README.md).
Bridge previews never submit withdrawals. See the [performance results](docs/v1.9-evidence.md)
and [open latency target](https://github.com/tuminfei/ic_agent/issues/97).

## 1.8.0 release

The [SDK guide](docs/sdk-guide.md#working-with-180) covers signed status reads,
offline updates with durable submission records and typed asynchronous reads.
Run [17 examples](https://github.com/tuminfei/ic_agent/blob/v1.8.0/examples/README.md) from the v1.8.0 checkout.

## 1.7.0 release

The [SDK guide](docs/sdk-guide.md#working-with-170) covers resumable
snapshot imports, bounded asynchronous queries and offline query signing.
Run [14 examples](https://github.com/tuminfei/ic_agent/blob/v1.7.0/examples/README.md) from the v1.7.0 checkout.

## 1.6.0 release

Try the [runnable examples](examples/README.md), including local AI application mocks.
The [new APIs](docs/sdk-guide.md#calling-applications-in-160) add high-level
call budgets, binary argument encoding, a certified subnet directory and
optional latency-based routing. Query verification remains per request.

## 1.5.0 release

The [SDK guide](docs/sdk-guide.md#subnets-deployment-and-snapshot-reads-150-release)
covers root-certified subnet discovery, binary chunk submission, deployment
deadlines and bounded snapshot downloads. Query verification still reads
state per request.

## 1.4.1 release

The [patch](docs/migration.md#141-release) refreshes the chunk inventory
when resuming a deployment in the same second as an earlier inventory read.

## 1.4.0 release

See the [SDK guide](docs/sdk-guide.md#binary-blobs-and-deployment-14-release)
for explicit binary blobs, local Wasm preflight, chunked installs and snapshot
receipts.

## 1.3.0 release

See the [upgrade notes](docs/migration.md#13-release) for optional
timing events, certified timestamps, management log queries, the local
DID generator, P-256 identities and experimental native verification.

## 1.2.0 release

Version 1.2.0 adds [certified state, multiple gateways and binary calls](docs/migration.md#12-certified-reads).
The installation instructions below use the published gem.
The following example assumes an existing Agent and a canister exposing a
certified public DID and a query named get returning a single value.

```ruby
actor = IcAgent::Actor.new(agent, id, metadata: IcAgent::SystemState.did_metadata(agent))
values = actor.invoke('get')
payload = IcAgent::Candid.encode_bytes([])
reply = agent.query_bytes(id, 'get', payload, timeout: 10)
decoded = IcAgent::Candid.decode_bytes(reply)
```

## IC compatibility

For **ic_agent 1.0.0, 1.0.1, 1.1.0, 1.2.0, 1.3.0, 1.4.0, 1.4.1, 1.5.0, 1.6.0, 1.7.0, 1.8.0, 1.9.0, 1.10.0, 1.11.0, 1.12.0, 1.13.0 and 1.14.0**, check the endpoints your gateway exposes.
The SDK uses several versions of the [IC HTTPS interface](https://docs.internetcomputer.org/references/ic-interface-spec/https-interface/).
A successful status request alone does not establish query or update support.
No minimum replica build or dfx version has been established.

| Operation | HTTP interface | SDK behavior |
| --- | --- | --- |
| Network status | GET `/api/v2/status` | `Client#status` returns CBOR bytes. This endpoint does not set the trust root. |
| Query | POST `/api/v3/canister/<id>/query` | `Agent#query_raw` checks node signatures by default. |
| Read state and poll | POST `/api/v3/canister/<id>/read_state` | `Agent#read_state_raw` verifies the certificate by default. `Agent#wait` uses the original request ID. |
| Update | POST `/api/v4/canister/<id>/call` | `Agent#update_raw` checks synchronous evidence or polls after HTTP 202. There is no automatic downgrade or write retry. |

Here `<id>` is the effective routing principal. For subnet routes, use
`IcAgent::Subnet.new(id)`. The corresponding paths use `/subnet/<id>/`
with the same API versions. The Agent permits subnet queries for
`list_canisters` and subnet updates for `create_canister` and
`provisional_create_canister_with_cycles` on the management canister.
Use provisional creation only on local networks.

The Agent defaults to the pinned mainnet root. For a local replica, pass
its trusted DER root explicitly as the fifth Agent argument. Never replace
the mainnet root with a key returned by a gateway. A signed node reply
does not prove a canister's certified application data. See the
[verification and routing policy](docs/migration.md#certified-protocol).

### Canister interfaces

| Interface | Supported operations |
| --- | --- |
| Candid and DID | Binary and hex codecs, recursive types and instance-local Actor methods |
| ICRC-1 and ICRC-2 | Metadata, balances, fees, transfers, approvals, allowances and delegated transfers |
| ICRC-3 | Block iteration and archive callbacks |
| ICRC-7 and ICRC-37 | NFT ownership, transfers, approvals, revocation and delegated transfers |
| Management and cycles | Selected lifecycle and settings calls, Cycles Ledger withdrawals and legacy Wallet adapters |
| ICP Ledger and NNS Governance | Legacy account identifiers and selected read-only governance queries |

Check the [pinned DID revisions and hashes](docs/protocol/interfaces.json)
and [method coverage](docs/migration.md#icp-019-through-icp-025) before
targeting a canister. Ledger and NFT state changes are exercised with
simulated state. No mainnet writes are part of this test suite.

### Tested environments

| Component | Version and scope |
| --- | --- |
| CRuby | 3.4, 4.0 and 4.1.0 on Linux x86_64, Linux ARM64 and macOS ARM64 |
| [PocketIC](test/pocketic/README.md) | Server 16.1.0 with `@dfinity/pic` 0.25.0. Two disposable instances exercise signed queries, updates, rejection and management calls. |
| [Reference SDKs](test/interop/README.md) | Rust `ic-agent` 0.51.0 and JavaScript `@icp-sdk/core` 6.1.5 for selected signatures, principals, request IDs, Candid and certificate samples |
| dfx | 0.30.1 supplied the Motoko compiler for the checked-in Counter fixture. Using the gem does not require dfx. |

## Installation

| SDK version | What changes |
| --- | --- |
| 1.0.0 | GitHub release with the IC routes above, Candid byte adapters and signed queries |
| 1.0.1 | Updates BLS and enum dependencies and adds native build diagnostics |
| 1.1.0 | Compiles DID with StringScanner and recursive descent, uses binary Candid internally, and adds update receipts, bounded queries and optional persistent HTTP. The public hex API remains available. |
| 1.2.0 | Certified state, gateway rotation, binary calls and query deadlines. |
| 1.3.0 | Timing events, management reads, P-256 and local DID generation. |
| 1.4.0 | Binary blobs, chunked deployment and snapshot receipts. |
| 1.4.1 | Fresh chunk inventory on same-second resume. |
| 1.5.0 | Certified subnet discovery, binary uploads, deployment deadlines and snapshot downloads. |
| 1.6.0 | Binary arguments, per-call budgets, certified subnet directory and optional latency routing. |
| 1.7.0 | Resumable snapshot imports, bounded asynchronous queries and offline query signing. |
| 1.8.0 | Signed status reads, offline updates with recovery records and typed asynchronous queries. |
| 1.9.0 | Public canister catalog, asset history, bridge previews, typed update recovery and query batches. |
| 1.10.0 | Experimental certified blocks, recovery records and bounded proxy requests. |
| 1.11.0 | Bitcoin reads, certified rate and ledger checkpoints, proxy plans and query groups. |
| 1.14.0 | Scoped transport policy, static site discovery, async clients and AI account reads. |
| 1.13.0 | Certified site reads, temporary Ledger replay, RPC plans and wallet approvals. |
| 1.12.0 | Experimental certified identities and HTTP streaming, ledger sync, portfolio queries, AI sessions and DID diagnostics. |

Use Ruby 3.4.0 or later. For native build prerequisites, see
[building from source](#building-a-candidate-from-source) below. Check the
[GitHub releases](https://github.com/tuminfei/ic_agent/releases) and
[RubyGems listing](https://rubygems.org/gems/ic_agent) separately before
selecting a version. A branch version may be unreleased.

Install the 1.14.0 release from RubyGems or download the gem
and its SHA-256 file from [GitHub Releases](https://github.com/tuminfei/ic_agent/releases).
The [Docker image](https://hub.docker.com/r/tuminfei1981/ruby_ic_agent) contains
the development environment and runs offline checks by default.

```sh
gem install ic_agent -v 1.14.0
ruby -e 'gem "ic_agent", "= 1.14.0"; require "ic_agent"; puts IcAgent::VERSION'
docker pull tuminfei1981/ruby_ic_agent:1.14.0
```

### Building a candidate from source

See the [1.x plan](docs/roadmap-1.x.md). Use CRuby with headers and a C toolchain.
For the bundled rbsecp256k1 build install Xcode Command Line Tools plus
`brew install autoconf automake libtool pkgconf` on macOS. On Debian install
`build-essential autoconf automake libtool pkg-config` and matching Ruby headers.
Run these commands from the checkout.

```sh
ruby bin/check-native
bundle install
bundle exec rake build
```

The offline check detects missing programs such as aclocal. A successful
build and installation are still required. With a compatible libsecp256k1
development installation (tested with 0.8.0), set PKG_CONFIG_PATH to its
pkgconfig directory if needed. For the system build use the following instead.

```sh
ruby bin/check-native --system-library
BUNDLE_BUILD__RBSECP256K1=--with-system-library bundle install
bundle exec rake build
```

For a standalone gem install, first run
`gem install rbsecp256k1 -v 6.0.2 --no-document -- --with-system-library`
if using the system library. Install the exact candidate from pkg and run
`ruby examples/offline.rb` outside Bundler.

### Migration from 0.2.1

The SDK no longer loads bitcoin-ruby, ctf-party or a global CBOR module.
If your application used those indirectly, declare its own dependencies
or use Ruby pack and unpack1 for hexadecimal data. Tagged SDK responses
expose tag and value through IcAgent::CBOR::Tagged. The decoder accepts
definite-length IC messages and streaming maps in IC responses.
It rejects other indefinite lengths, floats,
invalid UTF-8, duplicate keys, trailing data and nesting beyond 128 levels.
Review [dependency changes](docs/dependencies-0.2.1.md) before upgrading.

For a tagged response, use the SDK namespace and read the payload via
`value`. This offline example uses the self-described CBOR tag and an empty map.

```ruby
require 'ic_agent'
response = IcAgent::CBOR.decode(['d9d9f7a0'].pack('H*'))
raise unless response.is_a?(IcAgent::CBOR::Tagged)
raise unless response.tag == 55_799 && response.value == {}
```

**Before moving funds**, verify both addresses and balances if you used
integer subaccounts from 10 onward in 0.2.1. See the
[account identifier change](docs/migration.md#account-identifier-change).

## Offline quick start

Run this example with the installed gem. It makes no network requests.

```ruby
require 'ic_agent'

text = IcAgent::Candid::BaseTypes.text
bytes = IcAgent::Candid.encode_bytes([{ type: text, value: 'hello' }])
puts IcAgent::Candid.decode_bytes(bytes, text).first.fetch('value')
# hello
```

From a checkout, run [the complete example](examples/offline.rb). It validates a principal, constructs a 32-byte
subaccount, round trips Candid bytes and resolves a packaged ICRC-1 query
without opening a connection.

```sh
ruby examples/offline.rb
# owner=2vxsx-fae empty_args=4449444c0000 operation=query_raw
```

| API | Contract |
| --- | --- |
| Principal.from_str | Parses a textual principal. Use to_str for text and bytes for a binary string. |
| Identity.new | Creates a disposable Ed25519 signer. Use Identity.anonymous for anonymous calls. Never print a private key or signed request. |
| Candid.encode / decode | Hexadecimal strings. Use encode_bytes and decode_bytes for binary data. |
| Agent.query_raw | Query signatures are checked by default. Query authentication alone is insufficient for certified application data. |
| Agent.update_raw | Uses synchronous or polled certified responses. Reconcile UnknownOutcomeError by request_id before any further write. |
| Actor | Pass an [explicit DID](docs/migration.md#did-text-and-schema-inspection). Use invoke for methods with reserved Ruby names. |
| Standards | Use integer amounts and inspect ledger variants and NFT results per item. |

Read [the migration guide](docs/migration.md) for the 0.2.1 adapters,
subaccount address change, routing rules and verification policy. The
[local integration harness](test/pocketic/README.md) exercises signed calls
against disposable loopback instances.

## Migrating Agent error handling (ICP-008)

Rescue `IcAgent::Error` for SDK failures. The old `ValueError`, `TypeError`,
`AgentError` and `BaseException` names under `IcAgent` now inherit from it.
Existing positional calls and successful return values are unchanged.

| Agent failure | Rescue |
|---|---|
| Read transport failure or timeout | `TransportError` or its subclass `TimeoutError` |
| Invalid reply shape or status | `ProtocolError` |
| Malformed CBOR or Candid reply | `DecodeError` (a `ProtocolError`) |
| Query or update rejection | `RejectError` with explicit `reject_message` and optional `reject_code` |
| Failed certificate check, previously also returned false | `VerificationError` |
| Lost update response, poll timeout or done without a reply | `UnknownOutcomeError` |

These classes live under `IcAgent`. Malformed queries no longer return raw
CBOR. Error messages omit remote contents. The underlying failure class is
available as `cause_class` when wrapping a failure. Raw causes may contain
sensitive data and are suppressed. Treat rejection text as untrusted data.

```ruby
# Given an Agent, a target canister, a method and hex Candid arguments.
begin
  agent.update_raw(canister_id, method_name, arg_hex, timeout: 30)
rescue IcAgent::UnknownOutcomeError => error
  # Keep this binary ID to reconcile through the same effective route.
  pending_id = error.request_id  # Persist this ID and the effective route.
end
```

Resume with `agent.wait(effective_id, pending_id, timeout: 30)` on the
original route. Check the returned status before using the result.
Do not resubmit after a lost response or a polling error. A decoding or
verification error after submission also carries the update ID. An ID may
be absent before signing. Invalid polling options raise ArgumentError before
submission. The minimum supported Ruby is 3.4.

## Binary HTTP transport (ICP-009)

`IcAgent::Client.new(url)` still accepts the positional URL. Query, read_state
and status now return binary strings. The status timeout sets the read timeout
in seconds and is no longer sent as a URL parameter. A successful call returns
the request ID. A non-2xx read raises ProtocolError. An unsuccessful submission
raises UnknownOutcomeError with its ID. HTTP acceptance alone does not establish
the final update outcome.

```ruby
client = IcAgent::Client.new(local_url, open_timeout: 2, read_timeout: 10, read_retries: 1)
transport = IcAgent::HttpTransport.new(local_url)
response = transport.request(:get, '/api/v2/status', read_timeout: 4)
# response.status, response.headers and response.body are available separately.
```

The adapter performs one attempt. Client allows zero (default) to three extra
attempts on queries, state reads and status for 429, 503, connection failures
or timeouts. Updates always use one attempt. Endpoint version changes are
documented in docs/migration.md. Use a loopback URL for local tests.

## Performance report

**1.1.0 saves the most CPU when constructing large Actors and moving large
Candid values.** Small integer messages and certificate verification took
more CPU in this run. Keep Actors alive across calls and measure the mix
of messages your application actually sends.

### Three revisions on one host

On 2026-12-28 we ran the [same benchmark](test/release_benchmark.rb)
in three clean source archives with their own frozen dependency sets.
The columns are the released [1.0.0](https://github.com/tuminfei/ic_agent/releases/tag/v1.0.0),
the [DID parser alone](https://github.com/tuminfei/ic_agent/commit/1e394fda9c7d216ae844ab3ac9f02f356fcfcbb2)
and the [integrated 1.1.0 code](https://github.com/tuminfei/ic_agent/commit/38467ffd6aa57d20abb5e258b53c89c60a00836c).
The middle snapshot still reports version 1.0.0. Use its commit ID to identify it.

Each cell shows **process CPU time / elapsed time** per operation in the
indicated unit. The last column compares process CPU time with 1.0.0.

| Workload | 1.0.0 | AST only | 1.1.0 | CPU change |
| --- | ---: | ---: | ---: | ---: |
| Single-method Actor, µs | 361 / 2,009 | 56 / 66 | 57 / 96 | 6.3× faster |
| Actor with 16 nested options, µs | 74,624 / 221,647 | 177 / 323 | 112 / 142 | 668× faster |
| Governance Actor, ms, single observation | 31,671 / 107,138 | 9.83 / 16.69 | 9.79 / 20.17 | ~3,235× faster |
| ICRC-1 interface and balance signature, µs | 105 / 242 | 123 / 295 | 16.7 / 17.8 | 6.3× faster |
| Candid nat64 hex round trip, µs | 23.38 / 59.83 | 26.15 / 54.73 | 27.66 / 50.20 | 18% more CPU |
| Candid 1 MiB text byte round trip, ms | 92.25 / 220.82 | 95.03 / 200.97 | 1.48 / 3.00 | 62.5× faster |
| Request ID, µs | 22.52 / 49.29 | 22.55 / 55.49 | 21.71 / 42.23 | 4% less CPU |
| Fixed certificate verification, ms | 139.92 / 348.34 | 134.05 / 312.49 | 177.02 / 493.60 | 27% more CPU |

**Ruby objects allocated per operation** help separate reduced work from
changes in host load. They do not measure peak memory.

| Workload | 1.0.0 | AST only | 1.1.0 |
| --- | ---: | ---: | ---: |
| Single-method Actor | 759 | 207 | 207 |
| Nested options | 126,795 | 404 | 404 |
| Governance Actor | 48,805,194 | 20,940 | 20,940 |
| ICRC-1 interface and signature | 211 | 211 | 39 |
| nat64 / 1 MiB text | 117 / 147 | 117 / 147 | 84 / 102 |
| Request ID / certificate | 51 / 618,199 | 51 / 618,198 | 51 / 730,312 |

The AST step replaces Treetop and RubyTree with StringScanner, recursive
descent and per-document type resolution. It accounts for most of the
Actor improvement. The integrated version adds binary Candid cursors and
shares immutable interface descriptors. It also upgrades BLS and h2c.
The certificate comparison includes those dependency changes and cannot
isolate their individual costs. Signature, root, route and time checks
remain enabled in normal use. Review [migration details](docs/migration.md)
before relying on old parser internals or passing an explicit nonce factory.

### Waiting, concurrency and verified queries

With 16 synthetic reads and a 20 ms delay in each transport call, the
serial batches took **396, 448 and 416 ms** respectively. A four-worker
1.1.0 batch took **118 ms**, a 3.53× reduction in elapsed time relative
to serial 1.1.0. CPU time rose from 5.61 to 7.89 ms per batch. Only this
offline stub disables query verification. It models overlapping waits.

Use `agent.query_many(requests, concurrency: 4, timeout: 30)` for an array
of positional `query_raw` arguments. Each result has an input index, value
and error. The caller waits for the batch. For updates, `submit_update`
waits for the first response and returns a receipt. Call `receipt.wait`
later or resume by the original binary ID with `resume_update`. Cancelling
a wait does not undo a submitted update. Never resubmit an uncertain write.

Two independent PocketIC 16.0.0 instances ran 1.1.0 with the optional
persistent transport. Each row covers 16 **verified** queries per instance.
Each query made one query request and one subnet read. All 128 reads
returned the expected counter value after one update and two receipt waits
per instance. Both instances also passed certified rejection and management
checks. No mainnet calls were made.

| Workers | Queries/s, run 1 / run 2 | p95 and p99 service time in ms, run 1 / run 2 |
| ---: | ---: | ---: |
| 1 | 1.88 / 1.46 | 764 / 1,197 |
| 4 | 1.69 / 1.07 | 3,249 / 5,738 |
| 8 | 1.99 / 1.89 | 4,869 / 5,114 |
| 16 | 2.07 / 1.96 | 7,723 / 8,109 |

With only 16 observations, nearest-rank p95 and p99 both equal the
maximum. Per-query service time excludes queueing. For latency-sensitive
verified reads start with concurrency 1 and measure before raising it.
For independent I/O-bound reads try a small batch first. These tests do
not establish mainnet capacity or a benefit from connection pooling alone.

### Reproducing the comparison

Apple M1, macOS 27.2.1, CRuby 4.0.7, Bundler 4.1.4. The host was busy.
For each workload we collected five timed samples after one warm-up and
ran GC before each sample. The tables show independent medians. The large
Governance fixture was built once per revision due to its baseline cost.
Its ratio is indicative. Process CPU time excludes most scheduling delays.
Small differences can reflect noise. See [raw samples and iteration counts](docs/benchmarks/1.1.0.json).

Run from a repository containing the three commits. Provision each bundle
before denying network access. This example uses the macOS sandbox. On
Linux run the same Ruby commands in a container with `--network none`.

```sh
set -eu
script="$PWD/test/release_benchmark.rb"
work=$(mktemp -d)
for rev in v1.0.0 1e394fd 38467ff; do
  mkdir "$work/$rev"
  git archive "$rev" | tar -xf - -C "$work/$rev"
  (
    cd "$work/$rev"
    export BUNDLE_FROZEN=true
    bundle install
    bundle check
    sandbox-exec -p '(version 1)(allow default)(deny network*)' \
      sh -ec 'ruby test/offline_test.rb && bundle exec ruby "$1"' -- "$script"
  )
done
```

For the [PocketIC setup](test/pocketic/README.md), use
`IC_AGENT_CONCURRENCY=1 bundle exec rake test:integration` on loopback.
The [upstream DID replay](test/did/upstream/README.md) also passed all 52
pinned cases and matched 490 method signatures against the Rust reference.
The imported services require external flattening before use.

## Development and offline tests

Use Bundler 4.1.4 on each Ruby line so the lock format and resolver match.
Install development dependencies with network access. Install Steep 2.2.0
outside the frozen bundle for the positive and negative type checks.

```sh
gem install bundler -v 4.1.4 --no-document
BUNDLE_FROZEN=true bundle _4.1.4_ install
gem install steep -v 2.2.0 --no-document
bundle exec rake -T
# Disconnect external networking before running these checks.
ruby test/offline_test.rb
bash test/rake_groups.sh
bundle exec rake verify
bundle exec rake test:coverage
bundle exec rake test:types
bundle exec rake build
ruby test/package_check.rb "pkg/ic_agent-$(ruby -r./lib/ic_agent/version -e 'print IcAgent::VERSION').gem"
```

Run the [cross-SDK replay](test/interop/README.md) after provisioning the
locked Node and Rust dependencies. Run `bundle exec rake test:integration`
separately with the [PocketIC setup](test/pocketic/README.md) and loopback
enabled. The default suite runs offline with seeds 17 and 91.

To measure 1.1.0 binary throughput separately, run
`bundle exec ruby test/candid_benchmark.rb`. This benchmark round trips
a 1 MiB Candid text value. It does not measure network latency or certificate
verification. For small messages and certificates use
`bundle exec ruby test/benchmark.rb`.

For an isolated default suite use Docker. Only the build needs network access.

```sh
docker build --no-cache -t ic-agent-dev .
docker run --rm --network none ic-agent-dev
```

See the [1.x test plan](docs/roadmap-1.x.md) and
[baseline evidence](docs/issue-20.md) for acceptance criteria and limitations.

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/tuminfei/ic_agent. This project is intended to be a safe, welcoming space for collaboration, and contributors are expected to adhere to the [code of conduct](https://github.com/tuminfei/ic_agent/blob/main/CODE_OF_CONDUCT.md).

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

## Code of Conduct

Everyone interacting in the IcAgent project's codebases, issue trackers, chat rooms and mailing lists is expected to follow the [code of conduct](https://github.com/tuminfei/ic_agent/blob/main/CODE_OF_CONDUCT.md).

See the [migration guide](docs/migration.md) for identity, certified transport and Candid changes.
