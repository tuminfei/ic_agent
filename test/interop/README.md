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
expiry 127 and one text argument. Each curve gets one disposable key shared
over stdin within a run. Ruby checks the two reference signatures. No
serialized secret belongs in a log or fixture. X2 compares the UTF-8 text
测试 in both directions for each reference SDK. X3 uses the same BLS root,
tree and certificate in all three implementations per case. All must accept
fresh evidence and reject evidence 600 seconds old or changed after signing.
The certificate clock and disposable root vary across runs. No network
round trip is involved. The 0.2.1 Ruby contracts are replayed separately
through spec/compatibility and test/consumer.rb. This corpus does not
establish coverage of every IC type, delegation or application.
