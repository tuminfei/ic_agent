# Changes

## 1.15.0 (unreleased)

- Add optional response limits, durable typed update records and verified
  downloads backed by private temporary files.
- Coalesce concurrent DID compilation, bypass inactive measurements,
  simplify single-origin selection and compact Ledger blob storage.
- Add ICRC-10 discovery, ICRC-25 permission requests, model capabilities,
  bounded nested JSON output and authenticated AI session snapshots.
- Keep HTTP/2 experimental. See [measurements](docs/v1.15-evidence.md).

## 1.14.0

- Add block-scoped AgentConfig, async code generation and optional error
  diagnostics. Consume wallet approvals on denial.
- Check certified module and interface pins before asset discovery. Verify
  multi-response site proofs and complete downloads before writing to IO.
- Add identity-bound AI reads, bridge observations, RPC cost queries and
  Management public-key plans.
- Compact Ledger spool indexes, reuse Candid field maps per decode and
  reduce allocation in aggregate metrics. Keep HTTP/2 experimental.
- See [migration](docs/migration.md#upgrading-from-1130) and [validation](docs/v1.14-evidence.md).

## 1.13.0

- Read advisory asset inventories using separate pinned DIDs. Verify exact
  static-site paths, identity-encoded HTTP 200 and sequential 206 responses.
- Add temporary-file Ledger replay, scoped recovery journals, aggregate
  metrics, indexed async results and one-use wallet approval objects.
- Extend Bitcoin snapshots, EVM and Solana request plans, governance cursors,
  subnet counter decoding and AI session limits.
- Add CLI drift reporting, portable fixtures and 20 offline examples.
  See [migration](docs/migration.md#upgrading-from-1120) and [local validation](docs/v1.13-evidence.md).

## 1.12.0

- Add experimental certified identities, a bounded GET gateway and wallet request verification.
- Add certified ledger sync, local asset plans, portfolio queries, route limits,
  wallet reads, AI session budgets and offline DID diagnostics.
- Reuse a bounded Candid wire description and optimize blobs and fixed integers.
- See the [migration notes](docs/migration.md#upgrading-from-1110) and [validation record](docs/v1.12-evidence.md).

## 1.11.0

- Add read-only Bitcoin queries, bounded UTXO pagination, SNS and NNS reads, and a certified CMC rate.
- Check an experimental HTTP V2 GET profile and resume verified ICRC-3 suffixes from a saved checkpoint.
- Prepare management, Bitcoin, Solana, Ethereum and AI proxy arguments without spending cycles.
- Observe, wait for and cancel groups of asynchronous queries. Reuse frozen type descriptions and decode integers directly.
- Add 15 offline examples and independent Rust/Python vectors. See [migration notes](docs/migration.md#1110-release).

## 1.10.0

- Verify a recent ICRC-3 suffix across archives using anonymous signed-query verification.
- Export authenticated status recovery records for typed submissions and lost responses.
- Validate bridge recipients and provide separate fee estimates, NNS reads and XRC/EVM proxy inputs.
- Reduce single-Blob encoding allocations. Add registry drift checks, tail traces and ten examples.
- Keep HTTP/2 and shared authentication experimental. See [migration notes](docs/migration.md#1100-release).

## 1.9.0

- Add a seven-category mainnet catalog, ledger and Index reads, and four Minter query adapters.
- Support typed update receipts, status-only recovery and indexed query batches.
- Accept a missing final type separator before service and reuse the empty argument encoding.
- Add eight walkthroughs and separate native performance measurements.

## 1.8.0

- Sign and verify update status reads separately from submitting an offline update.
- Reserve an application-owned checkpoint before a signed update can leave the process.
- Run typed Actor and generated-client queries on a bounded pool.
- Observe encoding, authenticated state reads, pool wait, connection setup and asynchronous queue time.
- Keep HTTP/2 and shared authentication reads experimental. Add three loopback examples.

## 1.7.0

- Import snapshots from rewindable binary sources with a local checkpoint and verified segment readback.
- Run read-only queries on a bounded pool with cancellation and wait deadlines.
- Sign ordinary canister queries offline, inspect their bindings and verify replies on submission.
- Add three local examples and independent Rust and Python fixtures.
- Keep per-query authentication and the existing HTTP transports. The experimental sharing and HTTP/2 benchmarks missed their targets.

## 1.6.0

- Encode high-level Candid arguments directly as bytes and preserve typed results.
- Add per-call budgets to Actors, generated clients and Interface.
- Read root-certified subnet IDs and types and optionally select routes by latency.
- Add ten runnable examples including two simulated AI workflows.

## 1.5.0

- Discover subnet membership through root-certified ranges and label the source of by-ID ranges.
- Submit binary Candid arguments while retaining typed receipts and hex compatibility.
- Bound deployment work by one deadline and check cancellation before sending and while waiting.
- Read snapshot metadata and stream bounded windows of Wasm or memory to a caller-owned IO.

## 1.4.1

- Fix same-second chunk inventory reads during deployment recovery. With
  the default Agent, each new stored_chunks call gets its own nonce. A
  custom nonce factory still takes precedence. No update is retried.

## 1.4.0

- Add a binary Candid blob view and a per-decode blob budget.
- Plan and verify chunked deployments, with separate store routing and receipts.
- Add explicit snapshot operations and support older deployment history variants.
- Return nil for a certified absent module hash and reject incomplete proofs.

## 1.3.0

- Add opt-in timing events and an experimental native certificate verifier.
- Read certified creation and installation times, canister metrics and filtered logs.
- Generate Ruby clients and RBS from local DID files with ic-agent generate.
- Support P-256 user identities, PEM imports, external signers and delegations.

## 1.2.0

- Add an offline Go peer alongside Rust and JS.
- Read certified canister metadata, subnet metrics and boundary nodes.
- Add opt-in HTTPS rotation, independent pools and certified discovery.
- Add binary queries, updates and recovery, plus query deadlines and cooperative cancellation. Keep legacy raw adapters.

## 1.1.0

- Replace Treetop and RubyTree with a bounded StringScanner DID parser and compiler. See the [migration notes](docs/migration.md#did-text-and-schema-inspection) for changed AST internals.
- Add update receipts, status recovery, cancellable waits, bounded queries and opt-in HTTP connection reuse. Explicit nonce factories now affect request IDs.
- Keep distinct quoted field names separate on the wire and encode large integers next to binary fields without encoding conflicts.

- Read and write binary Candid directly, retaining the hexadecimal entry points.
- Separate signed request construction, reply handling and update polling from Agent.
- Add byte-level, schema and protocol regression checks and a large-message benchmark.

### Dependency updates developed on the 1.0.1 branch and shipped in 1.1.0

- Update BLS and enum dependencies. Refresh the locked h2c and rubyzip versions.
- Add offline native build checks and system library instructions.

## 1.0.0

- Requires Ruby 3.4 or newer. Removes implicit global CBOR and bitcoin-ruby dependencies.
- Adds explicit request outcome errors, signed query and certified update checks, delegation validation, PKCS#8 import and export, and external signers.
- Adds binary Candid adapters, recursive types, instance-local Actor calls and versioned interface selection.
- Adds ICRC ledger, archive, NFT, Cycles Ledger, management and read-only governance clients.
- Corrects multi-digit subaccount identifiers. Review [migration guidance](docs/migration.md) before using a derived account.
- Adds isolated offline checks, PocketIC, cross-SDK sample replay, typed consumer examples and coverage gates.
