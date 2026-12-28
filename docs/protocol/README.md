# Weekly upstream review (ICP-006)

The upstream.json ledger stores comparison version, source,
module, acceptance checks and priority. A null version has no reviewed pin yet.
Record a dated revision or immutable digest before relying on it for conformance.

For agent-go, compare full commit IDs. The [initial comparison](../sdk-parity.md)
uses an alpha tag as a source reference only. Run the [offline replay](../../test/interop/README.md) after dependency setup.

1. Each Monday the maintenance agent or maintainer reviews the listed sources
   and the Ruby maintenance branches. Compare stable versions and protocol history.
   Review related ICRC and DID revisions monthly. If a source cannot be checked,
   record BLOCKED with the reason. Never infer “no change” from missing data.
2. Collect observations in a temporary JSON array, for example
   `[{"source":"interface","revision":"fixture.1"}]` for a synthetic dry run.
   Use a stable version or revision, not the date of the review.
3. Run `ruby bin/upstream-report /path/to/observations.json`. It only reads files
   and prints proposed Markdown tasks. Replace the previous draft with this output.
   Compare source + revision against open and closed reviews before proposing new work.
4. In the weekly report record date, checked and missing sources, old and new
   revisions, links to actual changes, affected contracts, priority, tests and owner.
   Route incompatible changes through the decision template. Record “unchanged”
   only for checked sources. Do not edit issues, dependencies or pins automatically.
5. After review, link the decision and evidence in the PR updating the ledger.
   Keep an unresolved change visible until accepted or explicitly deferred.
