# Operating the 1.12 development SDK

Run the [offline examples](../examples/README.md) with disposable inputs.
The [evidence record](v1.12-evidence.md) distinguishes fixture coverage from
platform and network acceptance. Keep experimental paths opt-in until the
corresponding issue passes review.

## Certified identity

Supply a trusted root independently of the gateway. The local PocketIC
root belongs only to its test instance. Preserve binary encodings of the
delegation, sender info, signer principal and signature.

```ruby
identity = IcAgent::CertifiedIdentity.new(session_key, chain,
                                           sender_info: attributes, root_key: pinned_root)
verified = identity.sender_info(pinned_root)
```

Only query and call envelopes include sender attributes. A read_state
request authenticates with the delegation alone. An expired delegation
or stale delegation proof requires renewed credentials even when the
attribute proof is fresh.

The first link uses a canister signature. An issuer must match the key and
prove its certified data. Delegated subnets require a recognized type.
Attributes are opaque application data. Apply your own issuer allowlist,
audience, freshness and authorization policy before relying on a claim.
On expiry obtain fresh proofs. Never log an envelope, signature or claim.

## HTTP gateway and certified assets

Use a verified agent and an explicit asset canister. Reads use anonymous
queries. Only plain GET or a single lang parameter with Accept is covered.
The fallback profile requires a fully revealed single path. The response
must authenticate status, Content-Type and the complete body. No other
header authorizes an action. Reject upgrade responses and do not follow
redirects automatically. Keep byte, call and time limits low enough to
buffer the response safely.

Use an immutable local directory under your control. Exclude symlinks.
Populate the manifest from an independently verified inventory. A diff
only reports paths and chunk metadata. Review the destination and batch
before reusing confirmations. Discard the journal if any binding changes.
An empty file still needs a file entry even when its chunk count is zero.
The download helper requires HTTP 200. A certified error page or partial
response raises ProtocolError. Remote inventory discovery, uploads and
deletes are outside this preview.

## Ledger sync and Rails

Use a unique key on network, ledger and block index. Reject a duplicate
with a different hash. Persist the entire point with the imported row and
roll back both on failure. In the Rails job the import callback must raise
or return false on failure. Prefer save! to surface validation errors. A worker losing the cursor compare-and-swap
must reread the row. Put external effects in a transactional outbox.
If the root, checkpoint or chain changes, quarantine the cursor and
reconcile against a trusted tip. Keep index history separate from settlement.
See [the bounded import API](sdk-guide.md#read-a-portfolio-and-consume-verified-history).

## Wallet integration

Pass the intended sender, target, method and exact Candid argument bytes
to a new SignerCall for each operation. Bind your JSON-RPC transport to an
authenticated origin and session. Send the permissions message first and
validate the reply through the same object.

```ruby
call = IcAgent::SignerCall.new(canister_id: target, sender: sender,
                                method: method_name, arg: argument_bytes)
permission_message = call.permissions
consent_input = call.consent_arguments(language: 'en')
```

The application must explicitly authorize the ICRC-21 update to obtain
consent text. Show the verified intent to the user. After approval,
`call.request(permission_reply)` constructs the ICRC-49 message. Sending it
can execute an update. Keep the same object for `call.verified_reply(reply)`.
Decode the returned bytes with the pinned method type and check for
business errors. A lost response requires reconciliation. Never create a
fresh call as an automatic retry. No model output can grant permissions.

## Performance and rollback

Start with default transport and measure p95, p99, allocations and RSS
per operation. If using RouteProvider, set global and per-origin limits.
Inspect `stats` for active requests, cooling origins and refresh failures.
Per-origin quotas include in-flight requests on retired connections even
if the same URL returns during refresh. Use `start(agent, target, interval: 300)` for discovery and `close` on
shutdown. A close timeout requires checking the worker before teardown.
Keep independent query verification enabled and HTTP/2 confined to tests.

Stop submissions before rolling back. Drain active workers and connections,
save checkpoints and reconcile outstanding writes with the original sender,
route, root, DID and request ID. Retain network isolation and the current
journal. Pin 1.11.0 and its lockfile in a separate deployment. Resume reads
first. Only resume writes after outstanding operations are accounted for.
