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
