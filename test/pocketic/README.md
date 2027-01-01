# Counter integration (ICP-014)

Compiled from counter.mo using dfx 0.30.1 bundled moc with
`moc -c --idl counter.mo -o counter.wasm`. Verify SHA256SUMS after rebuilding.
Use the [PocketIC 16.1.0 release](https://github.com/dfinity/pocketic/releases/tag/16.1.0).
Check the compressed archive SHA-256 against GitHub before extracting it.
On macOS ARM64 the digest is
`9ae843fbb7ae6c6eb30137671c8629a80ef53b3a3652eb85b344847ac39f9fcd`.
Set POCKET_IC_BIN to its absolute executable path.
Run `npm ci --ignore-scripts --prefix test/pocketic` followed by
`bundle exec rake test:integration` from the checkout. Only the harness
reads a loopback root. Both instances and their servers are disposed in
finally blocks. Network proxies must not handle localhost connections.

Each instance also creates a disposable managed canister. A second identity
must be rejected when trying to stop it. The controller confirms the running
state before stopping and deleting the canister. These writes are local only.

### Epic 55 concurrency probe

Run `IC_AGENT_CONCURRENCY=1 bundle exec rake test:integration` with the
same loopback setup. Each instance submits one increment, waits twice on
the same receipt, then executes 16 verified reads per concurrency level
(1, 4, 8 and 16). The opt-in persistent transport records HTTP requests
and worker IDs. The current uncached path must perform exactly one query
and one subnet read per result. The elapsed query samples exclude queue
time. With just 16 samples both nearest-rank p95 and p99 are the maximum.
This is a smoke test, not a production latency target. Use
`bundle exec ruby test/agent_concurrency_benchmark.rb` under the offline
guard for synthetic 20 ms waits without the replica or cryptographic work.

Run `IC_AGENT_RECOVERY=1 bundle exec rake test:integration` to discard the
successful gateway response locally and wait twice using the original ID.
The gateway submission and status reads are real. Loss is simulated.

For #73 set IC_AGENT_CONCURRENCY=1 and IC_PROFILE=default or pool.
Each of two fresh instances measures 500 verified reads per width by
default (override IC_SAMPLES for smoke runs). Each wave starts before
query_many, so elapsed times include worker creation and queueing. Pool
size is 16. JSON lines contain sorted seconds, throughput, CPU seconds,
HTTP count, GC cycles, end RSS in KiB and remaining thread count. Combine
the two sorted samples for nearest-rank percentiles. Use identical hardware,
Ruby and harness files when comparing the v1.2.0 checkout.

Set IC_P256=1 for a disposable P-256 caller, and IC_MANAGEMENT_READS=1
to require certified creation and last-install paths plus management metrics
and filtered logs. The managed canister initially has no installed module.
CI exercises both Ed25519 and P-256 and the original-ID recovery path.

Run `ruby test/pocketic/summarize.rb base-default.log base-pool.log native-default.log native-pool.log`
on four complete harness outputs. It requires two instances per group
and at least 1,000 samples per transport and width. Keep failed logs
separate and report incomplete attempts alongside valid comparisons.

Set IC_CLI_BIN to the absolute path to a trusted ICP CLI 1.11.0
executable for a read-only comparison. The harness uses an isolated
home, an anonymous query, the counter DID, a loopback URL and its explicit
test root. The hexadecimal result must equal the Ruby binary response.

For #82 and #83 set IC_DEPLOY=1. Only the harness-created disposable
canisters are changed. The harness checks chunk reuse, explicit snapshot
restore, a separate store, repeated chunks, and simulated reply loss after
an actual installation. It also tests ordinary install_code.

For the #84 experiment use the same native library and IC_SAMPLES=500 with
IC_AGENT_CONCURRENCY=1. Run IC_PROFILE=pool and default with IC_INFLIGHT=0
and 1. Save each complete output separately and pass the logs to
`ruby test/pocketic/compare_inflight.rb`. The experiment runs only in
this harness. Never use it to alter verification in production.

The IC_DEPLOY=1 regression for #82 fixes the expiry on a dedicated Agent
with the default nonce policy. It interrupts the first upload after submission,
confirms the original ID on the separate store, then expects a new inventory
ID and exactly two more uploads for four chunks with one duplicate. The
installation reply is dropped locally and recovered by ID without resubmission.

For #86 reverse the order of the on/off pairs as well. Keep diagnostics
separate from the performance gate. With IC_PHASES=1 the harness emits
PHASES rows with [event count, total seconds] per phase. State reads include
transport and certificate decoding. The lock phase measures initial slot
acquisition. Timings overlap and cannot be summed into request latency.

Set IC_UPLOAD_PROFILE=1 separately for #90. Two instances alternate the
hex adapter and binary submissions with fresh nonces and identical data.
Each JSON row contains 20 samples per path in seconds after warmup.
Use test/upload_encoding_benchmark.rb offline for the encoding step alone.

IC_SUBNETS=1 creates two application subnets and checks the route against
the simulator topology. IC_DEPLOY=1 also verifies cancelled receipt recovery
on both transports, replacement, unauthorized and deleted snapshot reads,
and byte-for-byte reassembly of a Wasm snapshot.

## v1.6 harnesses

Rebuild the deterministic mock with the same moc using
`moc -c --idl ai.mo -o ai.wasm`. Normalize trailing whitespace on the DID
and move it to examples/ai/ai.did before checking SHA256SUMS.
The mock application implements its own contract. The separate upstream
fixture is from [caffeinelabs/llm e54792b](https://github.com/caffeinelabs/llm/blob/e54792ba2cd550878076ae5963be4d27640417fe/examples/quickstart-agent-motoko/deps/candid/w36hm-eqaaa-aaaal-qr76a-cai.did).
From the checkout root, replay its independent JS encodings with
`node test/pocketic/ai-vectors.mjs | cmp - test/fixtures/ai/vectors.json`.
The local [examples](../../examples/README.md) require no model or paid service.

For #86 use IC_REUSE_WORKERS=1 and IC_SAMPLES=250. Run all four combinations
of transport and sharing, then repeat in reverse and compare all eight logs.
Only the homogeneous counter workload uses a fixed worker pool. No production
code imports this experiment.

For #97 use the native bundle and IC_NATIVE_LIB as above. Set IC_TYPED_PROFILE
to default or pool, and IC_TYPED_HEX to 1, 0 or paired. Run
`node test/pocketic/run.cjs` for each case. The paired mode alternates
order within one process, retaining 500 samples per path per instance.
Run `bundle exec ruby test/pocketic/routes.rb` separately for the loopback
latency probe. It uses no external hosts.

## v1.7.0 local measurements

Use the native bundle and absolute IC_NATIVE_LIB from [native setup](../../native/README.md).
Run from the project root. Each invocation creates two independent instances.
On macOS set IC_PEAK_RSS=1 for typed runs to emit /usr/bin/time -l process
peak RSS on stderr. Omit it elsewhere. Keep the system idle during a sweep.

```sh
bundle exec ruby test/pocketic/prepare.rb
for transport in default pool; do
  for mode in 1 0 0 1 paired paired; do
    IC_TYPED_PROFILE=$transport IC_TYPED_HEX=$mode node test/pocketic/run.cjs
  done
  for on in 0 1 1 0; do
    IC_AGENT_CONCURRENCY=1 IC_PROFILE=$transport IC_INFLIGHT=$on IC_REUSE_WORKERS=1 IC_SAMPLES=250 node test/pocketic/run.cjs
  done
  IC_AGENT_CONCURRENCY=1 IC_PROFILE=$transport IC_OVERLAP=1 IC_PHASES=1 IC_SAMPLES=500 node test/pocketic/run.cjs
done
```

The fixed disposable identity belongs to this loopback fixture only. Extract
JSON rows separately from PASS lines. OVERLAP rows record query completion,
read start and read completion using the monotonic clock. Within each wave,
take the earliest read as leader and skip starts before it finishes. Repeat
for the remaining reads. This estimates sharing under the observed schedule
without changing when reads begin. PHASES rows report diagnostic totals.
The snapshot test injects lost replies after submission and launches a fresh
Ruby interpreter with disposable controller material sent over an anonymous
pipe. Run it only through the isolated counter harness.

## v1.8.0 measurements

Use the same typed workload as above in three rounds. Reverse the four
independent modes to `0 1 1 0` in the second round. Keep just the JSON
lines, add the one-based integer `round` to each row and store as gzipped
JSONL. On macOS match the maximum resident set size (bytes) from stderr
to rows in execution order as `peak_rss_bytes`. Linux reads VmHWM in
the Ruby process. Paired modes share process resource totals. For example:

    ruby test/pocketic/typed_summary.rb docs/benchmarks/1.8.0-macos.jsonl.gz

Set `IC_TYPED_PHASES=1` in separate independent runs for per-call phase
durations. Each successful counter read has two HTTP timings. The authenticated
state read overlaps the second HTTP interval. The binary encoding event
covers the frozen empty argument fast path. The legacy adapter has no
separate encoding event. Warmup events are discarded.

Run `ruby test/pocketic/replay_overlap.rb` offline to compare the previous
wave model with optimistic admission at query completion. The columns give
transport, wave width, sample count, original leaders and early leaders.
A partial final wave is kept within its own process.

To collect all three rounds on either platform, set `IC_NATIVE_LIB` and
`POCKET_IC_BIN` to the checked local artifacts and use a fresh output path.
Run from the checkout root with the native bundle installed.

    ruby test/pocketic/typed_matrix.rb /tmp/typed-run.jsonl.gz
    ruby test/pocketic/typed_summary.rb /tmp/typed-run.jsonl.gz

Keep the raw samples and record the git revision, runtime, operating system,
CPU and dependency versions separately. Do not combine platforms.

For the ICRC-3 fixture, run `python3 archive_vector.py > archive_vector.json`
and `moc -c archives.mo` with Motoko 0.16.2 in this directory. Review hashes
in SHA256SUMS before changing them. The Python script builds the witness and
hashes independently. The ledger and each archive run in separate canisters.
The launcher supplies the two archive addresses during ledger installation.

## 1.11 official archive check

Download ic-icrc1-ledger.wasm.gz from the
[official release](https://github.com/dfinity/ic/releases/tag/ledger-suite-icrc-2026-12-29)
to a temporary directory. Run `node test/pocketic/ledger.cjs /path/to/directory`
in the isolated environment with POCKET_IC_BIN set. The script verifies the
compressed Ledger hash before installation. The Ledger creates archives
automatically. Their certified module hashes must equal the published
ic-icrc1-archive.wasm.gz digest. Twelve disposable mint operations generate
the history. No external assets are used.

For ICP-072 run `bash test/pocketic/native_matrix NEW_DIRECTORY` on each
native host with the release-built IC_NATIVE_LIB and matching native/Gemfile.
Reserve the machine, close other workloads and retain the output even on
failure. Diagnostic phase durations can overlap.

## Pinned asset canisters

Before isolating networking, download
[assetstorage 0.33.1](https://github.com/dfinity/sdk/releases/download/0.33.1/assetstorage.wasm.gz)
as `legacy.gz` and [certified-assets 1.1.0](https://github.com/dfinity/certified-assets/releases/download/v1.1.0/canister-release.wasm.gz)
as `static_site.gz` in a separate directory. With POCKET_IC_BIN set,
run `node test/pocketic/assets.cjs /path/to/modules` on isolated loopback.
The harness checks compressed SHA-256 before installation and certified
module hash after decompression. Only disposable canisters receive
uploads. The Ruby client discovers the certified DID, checks a trusted
manifest, and verifies a complete site response and two ranges.

Run `IC_DURABLE=1 bundle exec rake test:integration` separately from other
recovery modes. A child process exits immediately after receiving the
gateway response. The parent restores the receipt and checks the counter.
Use `bundle exec ruby test/response_loopback.rb` on isolated loopback
to verify fixed, chunked and inflated response limits.
