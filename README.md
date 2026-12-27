# IcAgent

## Ruby Agent Library for the Internet Computer

`ic_agent` provides basic modules to interact with canisters on the DFINITY Internet Computer.

[![Gem Version](https://badge.fury.io/rb/ic_agent.svg)](https://badge.fury.io/rb/ic_agent)[![MIT License](http://img.shields.io/badge/license-MIT-blue.svg?style=flat)](LICENSE)


## Installation

This development branch targets CRuby 4.1.0 and requires Ruby 3.4.0 or later.
Projects on older Rubies should retain their previous lock until their runtime
is upgraded. The published gem may differ from this unreleased branch.

```
gem install ic_agent
```

### Migration from 0.2.1

The SDK no longer loads bitcoin-ruby, ctf-party or a global CBOR module.
If your application used those indirectly, declare its own dependencies
or use Ruby pack and unpack1 for hexadecimal data. Tagged SDK responses
expose tag and value through IcAgent::CBOR::Tagged. The codec is limited
to definite-length IC messages. It rejects indefinite lengths, floats,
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

### Features

1. principal create and generate
2. candid types encode & decode
3. support secp256k1 & ed25519 identity
4. canister DID file parsing
5. canister class, initialized with canister id and DID file
6. common canister interfaces: ledger, management, nns, cycles wallet
7. BLS Verify

### Modules & Usage

#### 1. Principal

Create an instance:

```ruby
require "lib/ic_agent/principal"
p = IcAgent::Principal.new # default is management canister id `aaaaa-aa`
p1 = IcAgent::Principal.new(bytes: '') # create an instance from bytes
p2 = IcAgent::Principal.anonymous() # create anonymous principal
p3 = IcAgent::Principal.self_authenticating(pubkey) # create a principal from public key
p4 = IcAgent::Principal.from_str('aaaaa-aa') # create an instance from string
p5 = IcAgent::Principal.from_hex('xxx') # create an instance from hex
```

Class methods:

```ruby
p.bytes # principal bytes
p.len # byte array length
p.to_str() # convert to string
```

#### 2. Identity

Create an instance:

```ruby
require "lib/ic_agent/identity"
i = IcAgent::Identity.new # create an identity instance, key is randomly generated
i1 = IcAgent::Identity.new(privkey = '833fe62409237b9d62ec77587520911e9a759cec1d19755b7da901b96dca3d42') # create an instance from private key
i2 = IcAgent::Identity.new(privkey = '833fe62409237b9d62ec77587520911e9a759cec1d19755b7da901b96dca3d42', type = 'secp256k1')
```

Sign a message and Verify:

```ruby
msg = "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"
sig = i.sign(msg) # sig = (der_encoded_pubkey, signature)
ver = i.verify(msg, sig[1])
```

#### 3. Client

Create an instance:

```ruby
client = IcAgent::Client.new(url = "https://ic0.app")
client.status
```

#### 4. Candid

Encode parameters:

```ruby
# params is an array, return value is encoded bytes
params = [{'type': IcAgent::Candid::BaseTypes.nat, 'value': 10}]
data = IcAgent::Candid.encode(params)

params = [{'type': IcAgent::Candid::BaseTypes.null, 'value': nil}]
data = IcAgent::Candid.encode(params)
```

Decode parameters:

```ruby
# data is bytes, return value is an parameter array
params =  IcAgent::Candid.decode(data)
```

#### 5. Agent

Create an instance:

```ruby
# Identity and Client are dependencies of Agent
iden = IcAgent::Identity.new
client = IcAgent::Client.new
agent = IcAgent::Agent.new(iden, client)
```

Query call:

```ruby
# query the name of token canister `gvbup-jyaaa-aaaah-qcdwa-cai`
name = agent.query_raw("gvbup-jyaaa-aaaah-qcdwa-cai", "name", IcAgent::Candid.encode([]))
```

Update call:

```ruby
# transfer 100 token to blackhole address `aaaaa-aa`
params = [
  { 'type': IcAgent::Candid::BaseTypes.principal, 'value': 'aaaaa-aa' },
  { 'type': IcAgent::Candid::BaseTypes.nat, 'value': 10000000000 }
]
result = agent.update_raw("gvbup-jyaaa-aaaah-qcdwa-cai", "transfer", IcAgent::Candid.encode(params))
```

#### 6. Read System State

Create an instance:

```ruby
# Identity and Client are dependencies of Agent
iden = IcAgent::Identity.new
client = IcAgent::Client.new
agent = IcAgent::Agent.new(iden, client)

time = IcAgent::SyetemState.time(agent, "gvbup-jyaaa-aaaah-qcdwa-cai")

subnet_public_key = IcAgent::SyetemState.subnet_public_key(agent, "gvbup-jyaaa-aaaah-qcdwa-cai", "pjljw-kztyl-46ud4-ofrj6-nzkhm-3n4nt-wi3jt-ypmav-ijqkt-gjf66-uae")
```

#### 7. Canister

Create a canister instance with candid interface file and canister id, and call canister method with canister instance:

```ruby
agent = IcAgent::Agent.new(iden, client)
gov_canister_id = 'rrkah-fqaaa-aaaaa-aaaaq-cai'
gov_didl = <<~DIDL_DOC
      // type
      type AccountIdentifier = record { hash : vec nat8 };
      type Action = variant {
        RegisterKnownNeuron : KnownNeuron;
        ManageNeuron : ManageNeuron;
        ExecuteNnsFunction : ExecuteNnsFunction;
        RewardNodeProvider : RewardNodeProvider;
        SetDefaultFollowees : SetDefaultFollowees;
        RewardNodeProviders : RewardNodeProviders;
        ManageNetworkEconomics : NetworkEconomics;
        ApproveGenesisKyc : ApproveGenesisKyc;
        AddOrRemoveNodeProvider : AddOrRemoveNodeProvider;
        Motion : Motion;
      };
      ......
DIDL_DOC

gov_canister = IcAgent::Canister.new(agent, gov_canister_id, gov_didl)
res = gov_canister.get_neuron_ids()
```

#### 8. canister: ledger, management, cycles wallet ..

canister common tools:

```ruby
ledger = IcAgent::Common::Ledger.new
ledger.canister.name()
```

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
submission. Ruby support is unchanged by this migration.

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
