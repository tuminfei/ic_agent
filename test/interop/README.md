# Interoperability replay

Install dependencies before disconnecting. Use the locked Cargo and npm files.
The reference SDKs are ic-agent 0.51.0 and @icp-sdk/core 6.1.5.

```sh
npm ci --ignore-scripts --prefix test/interop/js
cargo build --locked --bins --manifest-path test/interop/rust/Cargo.toml
# Disconnect network access before the following commands.
bundle exec ruby test/interop/check.rb
bundle exec ruby test/interop/proof.rb
```

X1 compares both sender principals and the request ID of a query with
expiry 127 and one text argument. Each curve gets one deterministic offline-only test identity shared
over stdin within a run. Ruby checks both reference signatures. Rust and Node verify the Ruby signature
with the public key from their imported identity and reject a modified
message. The public sender and request ID pairs agreed by both references
are frozen in check.rb. No
serialized secret belongs in a log or fixture. X2 compares the UTF-8 text
测试 in both directions for each reference SDK. X3 uses the same BLS root,
tree and certificate in all three implementations per case. All must accept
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
