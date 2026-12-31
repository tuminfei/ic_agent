# Weekly upstream review (ICP-006)

The upstream.json ledger stores comparison version, source,
module, acceptance checks and priority. A null version has no reviewed pin yet.
Record a dated revision or immutable digest before relying on it for conformance.

Track Rust and Python stable releases. The sixth Python field pins the PyPI source archive SHA-256. Keep historical fixtures for compatibility. Run the [offline replay](../../test/interop/README.md) after dependency setup.

1. Each Monday the maintenance agent or maintainer reviews the listed sources
   and the Ruby maintenance branches. Compare stable versions and protocol history.
   Review related ICRC and DID revisions monthly. If a source cannot be checked,
   record BLOCKED with the reason. Never infer “no change” from missing data.
2. Collect observations in a temporary JSON array, for example
   `[{"source":"interface","revision":"fixture.1"}]` for a synthetic dry run.
   Use a stable version or revision. For icp-py-core, include the lowercase
   `sha256` of the PyPI source archive. A matching version with no digest is
   reported as blocked. A checksum change requires separate review.
3. Run `ruby bin/upstream-report /path/to/observations.json`. It only reads files
   and prints proposed Markdown tasks. Replace the previous draft with this output.
   Compare source + revision against open and closed reviews before proposing new work.
4. In the weekly report record date, checked and missing sources, old and new
   revisions, links to actual changes, affected contracts, priority, tests and owner.
   Route incompatible changes through the decision template. Record “unchanged”
   only for checked sources. Do not edit issues, dependencies or pins automatically.
5. After review, link the decision and evidence in the PR updating the ledger.
   Keep an unresolved change visible until accepted or explicitly deferred.

## Public deployment drift

Run `ruby bin/public-canister-diff docs/protocol/public-canisters-1.9.json lib/ic_agent/public_canisters/registry`
to verify the packaged DID bytes. To review an update, substitute a separately
collected deployment snapshot and a directory of seven certified DID files
with the same names. A nonempty JSON difference returns status 1. Reordering
entries is reported too. Reconcile each change against its upstream source
and the certified canister metadata. This offline comparison never authenticates
the origin of the candidate or writes the registry.

For the 1.10 input projections, compare against the full
[XRC DID](https://github.com/dfinity/exchange-rate-canister/blob/main/src/xrc/xrc.did)
(SHA-256 `fbbc3ca8aac252dd6a88b9a3318ce23f8520f3f7365e137f2433370dc22b4fbe`)
and [EVM RPC DID](https://github.com/dfinity/evm-rpc-canister/blob/main/candid/evm_rpc.did)
(`9239cb0744733fe446b6d0dc45ac180452d1abaaad6591ca2b839c096a33318a`).
These are source snapshots, independent of deployment certification.
The Bitcoin witness vectors come from [BIP-350](https://bips.dev/350/).
Dogecoin mainnet version bytes follow [chainparams.cpp](https://github.com/dogecoin/dogecoin/blob/master/src/chainparams.cpp).

## 1.11 service snapshots

On 2026-12-31 an anonymous Agent read the certified candid:service metadata
of the existing Bitcoin, SNS-W, CMC, XRC, EVM RPC, Solana RPC and LLM IDs
on icp-api.io using the pinned IC root. The final seven entries of the
[manifest](public-canisters-1.9.json) record the new observations separately
from the original asset snapshot. Preserve exact bytes when checking drift.
The deployed EVM DID digest differs from the historical source digest above.
Use the deployed DID for the new projections and review changes manually.
The directory now has 14 DID files. The script checks bytes, not provenance.
