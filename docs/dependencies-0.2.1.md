# ICP-002 dependency inventory

Scope: 4f29e81 SDK with the unchanged repository lock. The
[baseline build](https://github.com/tuminfei/ic_agent/actions/runs/52114544243/job/161145010014)
installed the locked versions on Linux x86_64, Ruby 2.7.7.
No Ruby 3.4 or 4.x compatibility claim follows from that build.

| Runtime gem | Locked | Current use | Next decision and regression check |
|---|---|---|---|
| base32 | 0.3.4 | principal.rb | Keep. Check canonical text and checksum round trips. |
| bitcoin-ruby | 0.0.20 | identity.rb, agent.rb | Isolate mnemonic support only after checking seed vectors and implicit byte helpers. |
| bls12-381 | 0.3.0 | agent.rb | Keep pending independent certificate review. Verification rejection alone does not demonstrate positive BLS verification. |
| cbor | 0.5.9.6 | agent.rb, system_state.rb | Compile first. Check binary values, tagged replies and tree leaves. |
| ctf-party | 2.3.0 | agent.rb, candid.rb, identity.rb | Map hex conversions before replacing with pack/unpack. Compare byte-for-byte fixtures. |
| ecdsa | 1.2.0 | identity.rb and transitive h2c | Review explicit require and transitive use separately. Verify both signing algorithms. |
| ed25519 | 1.3.0 | identity.rb | Keep. Test native build, sender and PEM. |
| faraday | 2.7.10 | client.rb | Keep. Preserve Gemfile lower bound 2.7.4 when consolidating. Check offline adapter. |
| leb128 | 1.0.0 | candid.rb, utils.rb, system_state.rb | Keep. Compare signed integers, time and request ID. |
| rbsecp256k1 | 6.0.0 | identity.rb | Keep. Check native build and public key serialization. |
| ruby-enum | 0.9.0 | candid.rb | Defer replacement until opcode parity is demonstrated. |
| rubytree | 2.0.2 | canister.rb, ast/statement_parser.rb | Keep until parser migration. Exercise nested DID types. |
| treetop | 1.6.12 | ic_agent.rb, ast/ | Keep. Preserve Gemfile lower bound 1.6.12. Parse both embedded services. |

## Installation order and evidence

1. Preserve the passing baseline branch. All 13 runtime gems appear in both
   Gemfile and gemspec. Consolidate them in the gemspec in a separate change.
   Keep development tools in Gemfile. Review byebug independently from runtime failures.
2. The log records native builds for cbor, ed25519, rbsecp256k1, ffi,
   eventmachine, json, scrypt and byebug. Record per-platform failures with
   compiler, Ruby, Bundler and exact gem version before changing requirements.
3. Test the frozen developer bundle and an independent installation of the
   built gem from outside the checkout. Confirm the latter loads no repository
   files and needs no development tools. Run the same principal, CBOR and
   signing checks in both environments. No consumer installation has run yet.
4. Keep the old replay tied to its original lock. Do not overwrite the historical
   hash when adding platform support. Require review before removing dependencies.

## Upgrade branch decisions

The first resolution retained all 13 SDK libraries. Declare base64 (PEM)
and logger (legacy dependencies) explicitly for Rubies where they are bundled
separately. Preserve Faraday and Treetop floors for consumers. Keep Pry for
bin/console, Rake and RSpec in Gemfile only. Remove the unused byebug extension.
Package Ruby, Treetop, RBS, README and license files without requiring Git.

[Initial resolution](https://github.com/tuminfei/ic_agent/actions/runs/52115686900)
failed on all three versions because ctf-party 2.3 requires Ruby < 3.3.
Remove it and use pack('H*') and unpack1('H*') for SDK byte conversions.
The public API still accepts hex. Applications relying on global String
extensions supplied transitively by ctf-party must replace those calls.
Check the legacy PEM, request ID, Candid, sender and status vectors before
approval. Byte conversion changes touching identities and DER need focused review.

[Second run](https://github.com/tuminfei/ic_agent/actions/runs/52115882640)
resolved the lock. On Ruby 4.1.0 the C extensions for cbor 0.5.9.9 and
eventmachine 1.2.7 (via bitcoin-ruby 0.0.20) could not compile. Ruby 3.4.13
and 4.0.10 produced matching developer and consumer digests before the
focused Candid regression failed. test/install_check.rb pins that digest.

| Removed runtime dependency | Replacement | Review boundary |
|---|---|---|
| bitcoin-ruby | OpenSSL::KDF.pbkdf2_hmac with unchanged input, empty passphrase, SHA512, 2048 rounds and first 32 of 64 bytes | Check the legacy mnemonic fixture. No new normalization or validation. |
| cbor | IcAgent::CBOR for definite-length IC data, with UTF-8 and binary strings kept distinct | Compare a synthetic query, reply, tree and scalar boundaries with the previous native codec. Verify tagged values and malformed inputs. |
| ctf-party | Ruby pack and unpack1 | Confirm Candid and identity vectors, including PEM and request IDs. |

The frozen lock uses the 4.1 resolver output above with the removed libraries
and their exclusive transitive dependencies pruned. The legacy comparison
uses cbor 0.5.9.9 only on Ruby 3.4, outside the application bundle.

[First frozen run](https://github.com/tuminfei/ic_agent/actions/runs/52116468497)
showed Bundler 4.0.3 accessing Pathname::SEPARATOR_PAT on Ruby 4.1.0
when installing the local path gem. Align Bundler with the Ruby 4.1
image's RubyGems 4.1.4 rather than patching Pathname.
