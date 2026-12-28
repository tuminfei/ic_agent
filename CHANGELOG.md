# Changes

## 1.1.0 (unreleased)

- Read and write binary Candid directly, retaining the hexadecimal entry points.
- Separate signed request construction, reply handling and update polling from Agent.
- Add byte-level, schema and protocol regression checks and a large-message benchmark.

## 1.0.1 (unreleased)

- Update BLS and enum dependencies. Refresh the locked h2c and rubyzip versions.
- Add offline native build checks and system library instructions.

## 1.0.0

- Requires Ruby 3.4 or newer. Removes implicit global CBOR and bitcoin-ruby dependencies.
- Adds explicit request outcome errors, signed query and certified update checks, delegation validation, PKCS#8 import and export, and external signers.
- Adds binary Candid adapters, recursive types, instance-local Actor calls and versioned interface selection.
- Adds ICRC ledger, archive, NFT, Cycles Ledger, management and read-only governance clients.
- Corrects multi-digit subaccount identifiers. Review [migration guidance](docs/migration.md) before using a derived account.
- Adds isolated offline checks, PocketIC, cross-SDK sample replay, typed consumer examples and coverage gates.
