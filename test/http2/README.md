# Loopback transport experiment (ICP-081)

Run in a separate development gem home with the SDK runtime dependencies,
Node 24 and OpenSSL with -addext. Install `httpx` 1.10.0 and `http-2` 1.3.2
there, outside the frozen SDK bundle. Run `ruby test/http2/profile.rb` from
the project root. The harness launches only its own loopback TLS server and
uses a disposable certificate. No wallet, replica or public gateway is involved.

The HTTP/1.1 side uses IcAgent::PersistentTransport with one thread per call.
The HTTPX HTTP/1.1 control uses one persistent session per worker slot. The HTTP/2 side uses an HTTPX session and a multiplexed batch. All POST
synthetic bytes to the same 5 ms delay endpoint. For each width, run the
protocols in SDK, HTTPX HTTP/1.1, HTTP/2 order and then in reverse, skipping four warmups and retaining 32 waves per run.
Each row records the distinct connection count and wall-clock wave durations.
Compute throughput as width times wave count divided by summed seconds.
Use nearest rank for wave p95. This comparison includes client scheduling
overhead. It cannot isolate protocol cost or establish mainnet performance.
The reset and timeout probes are separate from the timing samples.

Each measured wave must return the requested number of responses. The server
echoes its negotiated protocol, connection port and, for HTTP/2, stream ID.
The streams field counts unique connection and stream pairs per 32 waves.

Save stdout and run `ruby test/http2/report.rb PATH`. Each row preserves
warmup times (including first connection), CPU and allocations. The report
returns nonzero if the throughput or p95 gate fails at either width. The
stats pairs give requests/second and p95 seconds in SDK, HTTPX/1.1, HTTPX/2
order. Keep control and failure probe output separately.

For the optional worker compatibility smoke test, install async 2.46.0
outside the SDK bundle and run `ruby test/http2/fiber.rb` offline.
This exercises Fiber scheduling around a bounded worker pool only.
