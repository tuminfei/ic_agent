# Interoperability replay

Install dependencies before disconnecting. Use the locked Cargo and npm files.
References are ic-agent 0.51.0, @icp-sdk/core 6.1.5 and
[agent-go v0.10.0-alpha](https://github.com/aviate-labs/agent-go/tree/cbc210abfc24766ef7854632a61d87f1f4e87cfe).
Use Go 1.26.4 with GOTOOLCHAIN=local. The Go harness is test-only.

```sh
npm ci --ignore-scripts --prefix test/interop/js
cargo build --locked --bins --manifest-path test/interop/rust/Cargo.toml
(cd test/interop/go && go mod download && go mod verify && go build -mod=readonly -o peer .)
# Disconnect network access before the following commands.
bundle exec ruby test/interop/check.rb
bundle exec ruby test/interop/proof.rb
```

X1 compares both sender principals and the request ID of a query with
expiry 127 and one text argument. Each curve gets one deterministic offline-only test identity shared
over stdin within a run. Ruby checks all three reference signatures. Rust, Go and Node verify the Ruby signature
with the public key from their imported identity and reject a modified
message. The public sender and request ID pairs agreed by both references
are frozen in check.rb. No
serialized secret belongs in a log or fixture. X2 compares the UTF-8 text
测试 in both directions for each reference SDK. X3 uses the same BLS root,
tree and certificate in all four implementations per case. All must accept
fresh evidence and reject evidence 600 seconds old or changed after signing.
The certificate clock and disposable root vary across runs. No network
round trip is involved. The 0.2.1 Ruby contracts are replayed separately
through spec/compatibility and test/consumer.rb. This corpus does not
establish coverage of every IC type, delegation or application.

The second X3 replay uses the immutable public fixture certificates.json
(SHA-256 `bedd398689a1aeba31e6444ada5382905ef046f68522582977781574751e9c3c`).
It was captured with proof.rb's synthetic root-only tree, a discarded
disposable signer and clock 1700000000000000000 ns. The expired case is
600 seconds older and the changed case alters the timestamp by one
nanosecond after signing. Ruby uses the injected clock. JS uses an offline
time offset. For archived fixtures only, the Rust harness uses the reference
hash-tree digest, ic-verify-bls-signature 0.6.0 and an explicit timestamp
window because Agent::verify uses wall time. The fresh run still uses
Agent::verify. No SDK verification settings change.

## ICP-051 · Go replay

The driver reads PKCS#8 Ed25519 or SEC1 secp256k1 via stdin and signs the
same synthetic message. Both peers reject a changed message. Never use
production keys. IC_GO_CHECK can point to an alternate build of peer.
Go uses VerifyCertificate with VerifyTime for live clocks and an explicit
300-second past / 60-second future window for the fixed archive clock.

For extra X2 inputs, go/main.go and go_check.rb construct independent values
from the same synthetic definitions. Empty arguments, bytes 00 80 ff, opt
text "ok", variant ok "yes", record 名 "值" and nat 2^128 + 1 each use a
single canonical encoding in this corpus. Run check.rb to regenerate both
in memory. Go checks each decoded value and compares the Ruby bytes with its own encoding.
Ruby decodes each Go result with the original types and checks the values.
The extended vectors cover Ruby and Go only. Report any peer difference
before changing a fixture.

For #77 rebuild both peers. check.rb also creates a fresh temporary
prime256v1 identity. Rust imports PKCS#8 and Go imports SEC1 over stdin.
Both return the public DER, sender, request ID, signature and encoded text.
The Ruby harness checks them in memory. Do not capture peer stdin.
The JS peer still covers Ed25519 and secp256k1 only.

## v1.6 replay

Run `(cd test/interop && shasum -a 256 -c SHA256SUMS)` before the replay.
The checksums pin the JS, Rust and Go dependency locks and the management
interface inventory. For a second Go lane copy the Go harness to a temporary
directory, select agent-go v0.9.2 there, and verify its Go module sum
`h1:hu57Zc+Egu5DvsK3eLh7DsJsHFgA8jPYcAbOyrmqRI0=` before building.
Set IC_GO_CHECK to that absolute peer path. Keep its nonzero result separate
from alpha. The Unicode record mismatch must remain visible alongside the
remaining vector results.

## Portable vectors (ICP-078)

Use the locked Rust crate (ic-agent 0.51.0) and a separate Python 3.13 environment
with icp-py-core 2.3.1 (PyPI wheel SHA-256
`a669700acaf3ac5cc628e37454c5badc495b88ac05f03ee5c4afaf3c6f2c5e8a`).
Install dependencies before isolating the processes. From the project root:

    cargo run --locked --offline --manifest-path test/interop/rust/Cargo.toml --bin portable | jq -S . | cmp - test/interop/portable.json
    python test/interop/portable.py | cmp - test/interop/portable.json
    bundle exec rspec spec/ic_agent/portable_spec.rb

Both generators independently encode synthetic arguments and compute request IDs
over those exact argument bytes, with anonymous sender and a fixed timestamp.
The rejection fixture is the untagged CBOR payload. The consumer adds tag 55799.
Both generators also decode the alternate child-first type table for opt vec nat32.
The value is equivalent but the wire bytes and thus request IDs are distinct.

Build the independent signed query producer with
`cargo build --offline --locked --manifest-path test/interop/rust/Cargo.toml --bin signed_query`.
Run `bundle exec ruby test/interop/signed_query.rb test/interop/rust/target/debug/signed_query`
in isolation, adjusting the path for CARGO_TARGET_DIR. The harness uses anonymous
pipes for a disposable identity and the signed query, signed status and signed update. The status path uses 32 bytes of value 7. Rust emits its update ID before the call envelope for independent comparison. Do not invoke the producer directly.

ICP-110 adds variant { Ok : opt nat32; Err : text } and 1 MiB of 0xad.
For the latter only the decimal encoded length and request ID are stored.
The public fixture commits to all bytes through the request ID. Both generators
decode the alternate child-first variant. Python 3.13.8 and the same Rust lock
independently produced the extended JSON using the commands above.

The synthetic HTTP V2 witness covers GET /hello and the text/plain bytes
hello. Reproduce with
`cargo run --locked --offline --manifest-path test/interop/rust/Cargo.toml --bin http_v2 | cmp - test/interop/http_v2.json`.
The Rust producer uses ic-http-certification 3.2.0. The offline Ruby spec
signs the independent witness root with a disposable test identity.

### 1.12 comparison

The baseline is 57f0af7. Use the locked ic-agent 0.51.0 generator and
icp-py-core 2.3.1 source digest in docs/protocol/upstream.json. The
sender_info binary checks request IDs with synthetic bytes only. It cannot
establish trust in a sender. Keep the historical HTTP 3.2.0 generator and
its output separate from the 4.0.2 response verifier.

With the locked dependencies cached, use a shared target directory outside
the checkout. Both programs read synthetic fixtures on stdin.

```sh
export CARGO_TARGET_DIR="$(mktemp -d)"
cargo build --offline --locked --manifest-path test/interop/rust/Cargo.toml --bin certified_sender
cargo build --offline --locked --manifest-path test/interop/http-verifier/Cargo.toml --bin ic-agent-http-check
bundle exec ruby test/interop/certified.rb "$CARGO_TARGET_DIR/debug/certified_sender" "$CARGO_TARGET_DIR/debug/ic-agent-http-check"
```

Reproduce the two localized fixtures with the same target directory.

```sh
for mode in exact fallback; do
  cargo run --offline --locked --manifest-path test/interop/http-verifier/Cargo.toml --bin profile -- "$mode" | cmp - "test/interop/http_$mode.json"
done
(cd test/interop && shasum -a 256 -c SHA256SUMS)
```

### 1.13 comparison

Use the portable commands above with [ic-agent 0.51.0](https://crates.io/crates/ic-agent/0.51.0)
(source SHA-256 `18fcd1e23bb72f99d23c5bc43b92118b9254b04586e857ac17aed2685d8c8617`)
and [icp-py-core 2.3.1](https://pypi.org/project/icp-py-core/2.3.1/)
(source SHA-256 `b9148fb5f23923eeacfee638426d6baf207b32225b0dbfac2b01893f1ca87dfd`).
Both encoders independently produce the six additional integer, boolean,
empty blob, option and vector cases and their request IDs.

Use `python test/interop/site.py | cmp - test/interop/site.json` in the
same Python environment. This builds synthetic exact-path witnesses from
Python hashlib and CBOR using the [1.1.0 static-site profile](https://github.com/dfinity/certified-assets/blob/v1.1.0/crates/canister-core/src/cert/primitives.rs).
The [asset source manifest](../fixtures/assets/sources.json) pins both DIDs.
Run the 1.12 certified.rb commands above to replay the valid 200 and 206
responses and changed bodies against [ic-response-verification 4.0.2](https://crates.io/crates/ic-response-verification/4.0.2)
(source SHA-256 `5f0ae4ad8496f66f812e02934d31027487dafb1efd1c34291da69990e398053a`).
The test certificate uses a synthetic root. It cannot prove a live deployment.

### 1.14 signed boundaries and short vectors

Repeat the portable commands above with the same 0.51.0 Rust agent and
2.3.1 Python source digests recorded under 1.13. Both produce identical
`signed_edges` (vec int64) and `shorts` (vec nat16) bytes and request IDs.
These are synthetic offline inputs. Preserve all prior vectors. Use
[Candid 0.10.42](https://crates.io/crates/candid/0.10.42) source SHA-256
`557d23fa2dc27a0ca3eb92d5f9220c9d1622b2c6b75f5cb5c93049088b7bdd4a`
and [candid_parser 0.4.4](https://crates.io/crates/candid_parser/0.4.4)
`24f227d3d1fbaef2f0d36b16e40177134971d2ddc5667eaa515c807b2a2f55df`.
Run the signed_query command above separately for signed state, query
and update envelopes. Do not save those transient envelopes.

To cross-check signing, pass the Python interpreter from that same pinned
environment as the second argument. Run with networking disabled.

```sh
bundle exec ruby test/interop/signed_query.rb test/interop/rust/target/debug/signed_query /path/to/venv/bin/python
```

With CARGO_TARGET_DIR set, use its debug directory instead. Rust signs a
query with nonce, request-status read and update. Ruby parses and checks
each envelope. Python independently re-derives the request ID and signs
the exact content through icp-py-core. The harness compares public keys
and signatures in memory. Never persist the transient inputs or stderr.

### 1.15 baseline (f32ec08)

Replay the portable commands above with Rust ic-agent 0.51.0
([crate](https://static.crates.io/crates/ic-agent/ic-agent-0.51.0.crate),
SHA-256 `18fcd1e23bb72f99d23c5bc43b92118b9254b04586e857ac17aed2685d8c8617`)
and [icp-py-core 2.3.1](https://pypi.org/project/icp-py-core/2.3.1/)
(sdist SHA-256 `b9148fb5f23923eeacfee638426d6baf207b32225b0dbfac2b01893f1ca87dfd`).
Keep signed vectors separate from portable Candid results. Compare against
the checked-in JSON without rewriting it. The Wasm section tests use
synthetic framing for [0.72.0](https://docs.internetcomputer.org/references/ic-interface-spec/changelog/)
and do not establish replica acceptance.
