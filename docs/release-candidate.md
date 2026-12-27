# Epic 19 candidate evidence

Candidate 1.0.0.rc1 is unpublished. No-Go until the final matrix, migration
review, independent signing, certification and asset reviews, and maintainer
decision are recorded. Do not push a version tag to test packaging. The
existing Docker publish workflow also reacts to version tags.

## Local reproduction

macOS ARM64, CRuby 4.0.10, Bundler 4.1.4. Network denied for SDK tests.
Run `bundle exec rake verify` (17 and 91, each 122 passed, no failures,
skips or network attempts), `bundle exec rake test:coverage` (2611/2876
overall, 1543/1605 core), and `bundle exec rake test:types` with Steep 2.2.0
installed outside the frozen bundle. The consumer example passes. The isolated
negative fixture has one ArgumentTypeMismatch. Run
`bundle exec ruby test/types/inventory.rb --list` for the 217 checked method
names. This inventory checks declarations, not implementation soundness.
See [interop replay](../test/interop/README.md) for X1–X3. The two real
PocketIC lifecycle tests are distinct from the simulated token ledgers.

## Performance

Five warmed median samples with test/benchmark.rb on the same host. Each
pair shows operations per second and allocated objects per operation.
The comparison uses a9569d9, the integrated Ruby upgrade, not a published
0.3.0 package. Keys are disposable. Certificate verification uses a fixed
tree and clock. Re-run on the final commit before release.

| Work | a9569d9 | Candidate |
| --- | --- | --- |
| Principal | 96124 / 149 | 98007 / 149 |
| Candid | 117240 / 128 | 121322 / 117 |
| Request ID | 120773 / 50 | 119540 / 51 |
| Certificate | 19.28 / 618895 | 19.38 / 619276 |

The initial request ID measurement was 56 objects. Removing redundant binary
copies reduced that to 51. The reference request IDs still agree.

## Package and rollback

The local 52-file build SHA-256 was
`a5d006f8df77262388b9a970fc93787cba54c1d007be80eba95ba07d5e11d7c3`.
This is a local artifact digest, not a published checksum. A new GEM_HOME
with a preinstalled dependency path passed test/install_check.rb --installed,
examples/offline.rb and test/consumer.rb from outside the checkout.
The Docker consumer installs its own dependencies from scratch.

For rollback stop writes and retain the pending request IDs and effective
targets. Reconcile each against verified state before any new submission.
Never replay a signed envelope. Restore the released 0.2.1 gem from
RubyGems with SHA-256
`b61f255709cd8a8a55b87ffa3783386997e4f495d2e6b224e88254bc8d79ff95`.
The local rehearsal used ruby:2.7.7-bullseye on aarch64-linux, Bundler
2.4.10 and the 4f29e81 lock with only the platform stanza adapted using
bd62c4d:test/platform_lock.rb. Provision native libraries during image build.
Install the gem outside the baseline project and run the following from
a read-only consumer without networking, with the fixture and script mounted.

```sh
ruby replay.rb legacy.json 0.2.1
```

Here replay.rb is test/consumer.rb and legacy.json is spec/fixtures/legacy/0.2.1.json.
Both 0.2.1 and the candidate passed the two principal and three Candid samples.
This smoke test does not verify legacy writes or an application migration.
