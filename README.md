# ic_agent

A Ruby client for the Internet Computer (IC). Encode Candid arguments, bind
a canister's DID to an Actor, sign requests and verify certified responses.

[Installation](#installation) · [Offline quick start](#offline-quick-start) ·
[IC compatibility](#ic-compatibility) · [Migration](docs/migration.md) ·
[Tests](#development-and-offline-tests) · [MIT license](LICENSE.txt)

## IC compatibility

For **ic_agent 1.0.0, 1.0.1 and 1.1.0**, check the endpoints your gateway exposes.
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
| [PocketIC](test/pocketic/README.md) | Server 16.0.0 with `@dfinity/pic` 0.25.0. Two disposable instances exercise signed queries, updates, rejection and management calls. |
| [Reference SDKs](test/interop/README.md) | Rust `ic-agent` 0.51.0 and JavaScript `@icp-sdk/core` 6.1.5 for selected signatures, principals, request IDs, Candid and certificate samples |
| dfx | 0.30.1 supplied the Motoko compiler for the checked-in Counter fixture. Using the gem does not require dfx. |

## Installation

| SDK version | What changes |
| --- | --- |
| 1.0.0 | GitHub release with the IC routes above, Candid byte adapters and signed queries |
| 1.0.1 | Updates BLS and enum dependencies and adds native build diagnostics |
| 1.1.0 | Uses a binary Candid cursor internally and separates request, response and polling logic. The public hex API remains available. |

Use Ruby 3.4.0 or later. For native build prerequisites, see
[building from source](#building-a-candidate-from-source) below. Check the
[GitHub releases](https://github.com/tuminfei/ic_agent/releases) and
[RubyGems listing](https://rubygems.org/gems/ic_agent) separately before
selecting a version. A branch version may be unreleased.

For the released 1.0.0, download the gem and checksum from the [GitHub release](https://github.com/tuminfei/ic_agent/releases/tag/v1.0.0).
Verify the download in the directory containing both files and install
the local package with network access for its dependencies. The download
command uses GitHub CLI. Skip it if you already have both files.

```sh
gh release download v1.0.0 --repo tuminfei/ic_agent --pattern 'ic_agent-1.0.0.gem*'
shasum -a 256 -c ic_agent-1.0.0.gem.sha256
gem install ./ic_agent-1.0.0.gem
ruby -e 'gem "ic_agent", "= 1.0.0"; require "ic_agent"; puts IcAgent::VERSION'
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
