# Counter integration (ICP-014)

Compiled from counter.mo using dfx 0.30.1 bundled moc with
`moc -c --idl counter.mo -o counter.wasm`. Verify SHA256SUMS after rebuilding.
Use the [PocketIC 16.0.0 release](https://github.com/dfinity/pocketic/releases/tag/16.0.0).
Check the compressed archive SHA-256 against GitHub before extracting it.
On macOS ARM64 the digest is
`41cf77e24effc381e21f5e07e908ed078783646e6de05ed52fd6973221f07e64`.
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
