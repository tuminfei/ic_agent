# IcAgent

## Ruby Agent Library for the Internet Computer

`ic_agent` provides basic modules to interact with canisters on the DFINITY Internet Computer.

[![Gem Version](https://badge.fury.io/rb/ic_agent.svg)](https://badge.fury.io/rb/ic_agent)[![MIT License](http://img.shields.io/badge/license-MIT-blue.svg?style=flat)](LICENSE.txt)


## Installation

This branch requires Ruby 3.4.0 or later. CI exercises CRuby 3.4, 4.0
and 4.1. Projects on older Rubies should keep their previous lock until
their runtime is upgraded.

For the released 1.0.0, download the gem and checksum from the [GitHub release](https://github.com/tuminfei/ic_agent/releases/tag/v1.0.0).
Verify the download in the directory containing both files and install
the local package with network access for its dependencies.

```sh
shasum -a 256 -c ic_agent-1.0.0.gem.sha256
gem install ./ic_agent-1.0.0.gem
ruby -ric_agent -e 'puts IcAgent::VERSION'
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
expose tag and value through IcAgent::CBOR::Tagged. The codec is limited
to definite-length IC messages. It accepts streaming maps for IC responses and rejects other indefinite lengths, floats,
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

### Offline quick start

Install the candidate gem in an isolated consumer and run [the complete
example](examples/offline.rb). It validates a principal, constructs a 32-byte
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
| Actor | Pass an explicit DID. Use invoke for methods with reserved Ruby names. |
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
begin
  agent.update_raw(canister_id, method_name, arg_hex, timeout: 30)
rescue IcAgent::UnknownOutcomeError => error
  # Keep this binary ID to reconcile through the same effective route.
  pending_id = error.request_id
end
```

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
Install dependencies with network access, then disconnect before running tests.

```sh
gem install bundler -v 4.1.4 --no-document
BUNDLE_FROZEN=true bundle _4.1.4_ install
bundle exec rake -T
bundle exec rake verify
bundle exec rake build
```

For OS-level isolation use Docker. Only the build needs network access.

```sh
docker build --no-cache -t ic-agent-dev .
docker run --rm --network none ic-agent-dev
```

See [issue 20 evidence](docs/issue-20.md) for baseline replay and limitations.

## Contributing

Bug reports and pull requests are welcome on GitHub at https://github.com/tuminfei/ic_agent. This project is intended to be a safe, welcoming space for collaboration, and contributors are expected to adhere to the [code of conduct](https://github.com/tuminfei/ic_agent/blob/main/CODE_OF_CONDUCT.md).

## License

The gem is available as open source under the terms of the [MIT License](https://opensource.org/licenses/MIT).

## Code of Conduct

Everyone interacting in the IcAgent project's codebases, issue trackers, chat rooms and mailing lists is expected to follow the [code of conduct](https://github.com/tuminfei/ic_agent/blob/main/CODE_OF_CONDUCT.md).

See the [migration guide](docs/migration.md) for identity, certified transport and Candid changes.
