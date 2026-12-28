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
