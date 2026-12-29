# Optional verification experiment (#74)

The default gem does not load Rust or Fiddle. For local trials build the
pinned DFINITY ic-verify-bls-signature crate with Cargo in a trusted checkout.
Set IC_NATIVE_LIB to the trusted absolute path below (.so on Linux).
Do not accept library paths from callers or the network.

```sh
cargo build --locked --release --manifest-path native/Cargo.toml
export BUNDLE_GEMFILE="$PWD/native/Gemfile"
bundle install
export IC_NATIVE_LIB="$PWD/native/target/release/libic_agent_bls.dylib"
# Disconnect external networking before replay.
ruby test/offline_test.rb
bundle exec ruby native/check.rb
bundle exec rspec -r ./native/replay.rb spec/ic_agent/certification_spec.rb spec/ic_agent/certified_state_spec.rb
```

Pass `native_bls: IcAgent::NativeBLS.new(path)` to Agent or Certification.
Applications using Bundler must include fiddle explicitly. No automatic
fallback on verification errors. The ABI only verifies the state root
signature. Ruby still checks trust, routes, time and each query signature.
Omit the keyword to return to the Ruby verifier. Run the separate loopback
profile with IC_NATIVE_LIB set to measure this implementation.
