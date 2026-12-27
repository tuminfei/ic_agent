# Issue 20 evidence and handoff

[Milestone](https://github.com/tuminfei/ic_agent/issues/20) · [Plan](../ROADMAP.md) · [Checks](../ACCEPTANCE.md)

Base 4f29e81e4bca72b6ea8a3e70005a02597001db13, gem 0.2.1. The baseline runner uses the unchanged SDK sources.
The starting plan is in PR 28. The historical instructions below apply to
[bd62c4d](https://github.com/tuminfei/ic_agent/tree/bd62c4d) only.
Use the [development instructions](../README.md#development-and-offline-tests)
for the new environment.

| Task | Evidence on 2026-12-27 | Status |
|---|---|---|
| ICP-006 | [Weekly process](protocol/README.md), [ledger](protocol/upstream.json), [ADR template](decisions/template.md), duplicate and invalid-input checks | Local checks passed, review pending |
| ICP-003 | Preload guard, transport self-test, seven former network spec files converted | BLOCKED on full two-seed replay |
| ICP-007 | [Fixtures](../spec/fixtures/legacy/0.2.1.json), [contract specs](../spec/compatibility/legacy_spec.rb), standalone fixture checks | BLOCKED on actual legacy SDK replay |

## Historical Linux replay environment at bd62c4d

Run `bash bin/replay-baseline` from the checkout with Docker available. The
Issue 20 PR workflow runs this command with read-only repository permissions.
The install stage uses the Ruby 2.7.7 image and Bundler 2.4.10. Only the image
copy of the original lock changes from arm64-darwin-22 to the Linux platform.
The source SHA is checked before replacement and frozen mode prevents dependency
resolution drift. Run `ruby test/platform_lock_test.rb` against the original
checkout, not the platform-adjusted copy. A Linux result is separate from
native macOS evidence.

After installation the test process runs in a read-only, network-disabled
container with a temporary writable /tmp. Never publish this legacy image.
This workflow is scoped to the 0.2.1 baseline. Retire or replace it when
ICP-002 changes the lock. Do not update the pinned hash to silence a failure.

## Automated replay for ICP-003 and ICP-007

Run `ruby bin/verify-offline` in the isolated baseline environment. It runs the
four standalone checks, checks the frozen bundle, then runs the focused specs
and two full RSpec processes. The manual commands below are for diagnostics.
The guard self-test must succeed before any SDK spec starts. The runner does not
install gems, update the lockfile, or provide OS-level network isolation.

The baseline inventory in test/offline_results.rb expects at least 11 focused
examples and 55 overall across 12 files, including three generated ledger cases.
These are source counts, not test results. Review any reduction before changing
the inventory. Additional spec files must contribute at least one passing example.
A missing audit, nonzero exit, wrong seed, duplicate, skip, failure, absent file,
or unequal ID sets blocks acceptance. Keep the two seed summaries with their
matching sorted-ID digests. Temporary JSON contains IDs and outcomes only.
If a run fails, diagnose privately before sharing redacted evidence.

The actual runner on JRuby 9.3.15.0 / Bundler 2.4.22 passed four standalone checks
then exited 1 at frozen bundle validation. All 39 exact registry versions were
absent from this JRuby environment. No RSpec process started. The synthetic results
test checks order independence and nine negative cases. It does not test the
RSpec hooks. The SDK sources, gemspec, Ruby pin and lockfile match 4f29e81.
The original lockfile SHA-256 is
`66d11110ea50407a5ba399e78ad9add424d3fdc0dd0ba3cab5fb8eb20268d769`.

## Reproduce

Run from the repository root. The following checks need no application gems.
They passed on system CRuby 2.6.10 and portable CRuby 4.0.10 on macOS ARM64.

```sh
ruby test/upstream_test.rb
ruby test/offline_test.rb
ruby test/legacy_fixture_test.rb
ruby test/offline_results_test.rb
```

The offline self-test runs in its own process. Five forced attempts raise
Offline::Blocked before transport. The final audit also rejects swallowed attempts.
The guard covers the SDK's Net::HTTP adapter and Ruby socket entry points.
It is not OS isolation for subprocesses or native extensions. Run the following
in a network-disabled environment after provisioning the original dependencies.

```sh
ruby -v
bundle -v
BUNDLE_FROZEN=true bundle check
BUNDLE_FROZEN=true bundle exec rspec spec/compatibility spec/ic_agent/identity_spec.rb spec/ic_agent/utils_spec.rb
BUNDLE_FROZEN=true bundle exec rspec --seed 17
BUNDLE_FROZEN=true bundle exec rspec --seed 91
```

Next action for the environment maintainer: provision the baseline CRuby 2.7.7
and a compatible arm64-darwin-22 bundle from the original lock. This machine's
active JRuby targets universal-java-11 and portable Ruby targets arm64-darwin-20.
Frozen platform checks fail. RSpec is missing, local gem cache is insufficient,
RubyGems DNS is unavailable and the Docker socket is inaccessible. Both seed
commands exited before collection. No example counts or full-suite passes claimed.

The implementer must attach the commands, exact environment, counts, failures,
skips and network audit results to the review. Require identical nonzero example
sets, zero failures, zero outbound attempts and no unreviewed skips. Confirm
the fixture replay twice before starting ICP-002 and then ICP-001. Do not
regenerate expected outputs from a newer SDK to get past this gate.

## What changed in the tests

| Former external dependency | Offline boundary | Still outstanding |
|---|---|---|
| Agent query, transfer and read_state | Client double, local CBOR replies, same request ID at poll, verifier rejection propagation | Local end-to-end positive BLS and transfer receipt, ICP-012/014 |
| Governance and NFT | Real DID parser and method dispatch, fixed Agent results | Real service schemas and replies, ICP-024/025 |
| Ledger, Cycles Wallet and Management | Intercept nested Agent construction, assert method, route and unwrapped values | Local balances and effective management routing, ICP-019/021/022 |
| SyetemState | Exact paths into synthetic labeled trees, LEB128 and tagged CBOR leaves | Authenticated live-equivalent state via ICP-012/014 |

## Fixture provenance and differences

- The JSON Candid bytes come from the null, text and nat assertions in
  spec/ic_agent/candid_spec.rb at the base commit. Existing Ed25519, secp256k1
  sender and request ID vectors remain in identity_spec.rb and utils_spec.rb.
- Principal examples are the canonical management and anonymous IDs. The new
  deterministic anonymous identity, clock, expiry, tagged response, DID method
  and state leaf are synthetic inputs based on the original public methods.
  They are not captured mainnet responses. The standalone check compares CRC
  encoding, short DIDL fields, expiry and the actual Certificate.lookup behavior.
- No SDK contract changes approved. Preserve SyetemState spelling, positional
  routing, hex input and string-keyed results until a migration is reviewed.
  Provider data, old network availability and disabled verification are not
  compatibility guarantees. A failed verification returning false is a legacy
  observation to revisit under ICP-008/012.

## Remote replay following the local blocker

[PR 29](https://github.com/tuminfei/ic_agent/pull/29) at bd62c4d is stacked
on PR 28. [Job 161145010014](https://github.com/tuminfei/ic_agent/actions/runs/52114544243/job/161145010014)
passed on Linux x86_64 on 2026-12-27. The BLOCKED entries above refer to the
original local machine. The remote run used Ruby 2.7.7 and Bundler 2.4.10,
with only the disposable lock's platform changed.

| Run | Passed | Failed | Pending | Outbound attempts |
|---|---:|---:|---:|---:|
| Focused seed 17 | 11 | 0 | 0 | 0 |
| Full seed 17 | 55 | 0 | 0 | 0 |
| Full seed 91 | 55 | 0 | 0 | 0 |

Both full runs reported the same sorted-ID SHA-256
`d9c860d4468957fea44af5bd9034f01692ac4e3e35157c3ce7a9ffaceafd263b`.
No independent review or native macOS result is implied. See the
[dependency inventory](dependencies-0.2.1.md) before preparing ICP-002.

## PR 30 upgrade verification

[PR 30](https://github.com/tuminfei/ic_agent/pull/30) builds Linux images
for Ruby 3.4, 4.0 and 4.1.0. The developer stage uses frozen Bundler 4.1.4.
The consumer stage installs the local gem into a fresh image from RubyGems
dependencies, without Gemfile or checkout. The two offline processes must
produce the same fixed digest. Check the image IDs and package manifest,
the separate Ruby 3.3 rejection and both seed summaries in each job.
The Ruby 3.4 reference job compares native and replacement CBOR bytes.
See [dependency decisions](dependencies-0.2.1.md) for the failure history.

Require independent review of identity and CBOR changes, Linux ARM64 and
macOS ARM64 evidence, and confirmation of required branch checks before
closing #20. Do not infer cross-platform support from lockfile entries.

## Stage gates and review

PR 30 can be reviewed as the cumulative diff from 4f29e81. PR 28 contains
the plan and PR 29 groups ICP-006/003/007 to reproduce the legacy baseline.
If the combined change needs rollback, revert the integration commit as a
unit. Reverting only the network guard could re-enable legacy network calls.
No release or version tag follows from acceptance.

The verify jobs cover three Ruby versions per architecture. Linux also runs
test/rake_groups.sh to check all three Rake groups and to require exit 1
for both an empty filter and a deliberate synthetic assertion failure.
On native macOS use bash bin/verify-macos. The OS sandbox must reject a
local bind before tests. The clean consumer has a separate gem home.
RuboCop Lint compares file, cop and source line counts with 4f29e81.
This is a code correctness gate and does not establish style compliance.

Independent AI review of 067744a confirmed the baseline and identity
vectors, flagged unsupported RSpec options, and requested invalid-tag and
duplicate encoded-key checks. The follow-up enables fail_if_no_examples,
adds the rejection cases, RBS and a migration example. Maintainer approval
of the scoped CBOR support and grouped rollback remains separate.

## Branch rules and native checks, 2026-12-27

[Rule 30632253](https://github.com/tuminfei/ic_agent/settings/rules/30632253)
is active for refs/heads/main with no bypass entries. The merge panel on
[PR 30](https://github.com/tuminfei/ic_agent/pull/30) marked verify (3.4),
verify (4.0) and verify (4.1.0) as Required, all from GitHub Actions.
Required checks alone do not establish stage acceptance.

[Run 52118763169](https://github.com/tuminfei/ic_agent/actions/runs/52118763169)
at 343953d passed six Linux jobs, the native CBOR reference and Lint/RBS.
Each Linux job reported 48 unit and 7 compatibility examples, both negative
controls exited 1, and the two offline runs matched the legacy 55 IDs.
The macos-15 runners were still queued at the time of this check. The next
run targets macos-26 and retains the native CPU assertion, OS network
sandbox, clean gem home and frozen bundle. Use one commit for final evidence.
