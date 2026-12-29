# Ruby SDK examples

Start with the [SDK guide](../docs/sdk-guide.md) or return to the [project README](../README.md).
Run commands from the v1.8.0 development checkout with CRuby 3.4 or later and the frozen bundle.
No wallets, private keys, model downloads or production credentials are needed.

## Offline

Run all six with `bundle exec ruby test/examples.rb`. For one example use
`bundle exec ruby examples/offline/candid.rb`, replacing the path as needed.
Each script checks its result before printing it. None sends requests.

| Script | Input and expected result |
| --- | --- |
| [offline.rb](offline.rb) | Anonymous owner, empty argument bytes and query mode |
| [offline/candid.rb](offline/candid.rb) | Unicode record with optional text and binary variant. A one-byte budget rejects two bytes |
| [offline/identity.rb](offline/identity.rb) | Disposable identity and a 32-byte subaccount. Only the public owner is printed |
| [offline/actors.rb](offline/actors.rb) | Two local echo adapters preserve text and integer types. An empty DID fails |
| [offline/ledger.rb](offline/ledger.rb) | Mock ICRC balance and allowance in integer units, with no expiry |
| [offline/deployment.rb](offline/deployment.rb) | Synthetic four-chunk Wasm plan. One confirmed hash and one repeat leave two missing |

If a dependency is missing, run `BUNDLE_FROZEN=true bundle check` and follow
[development setup](../README.md#development-and-offline-tests). Use the source checkout
for the scripts. They are not part of the installed library.

## Local network and simulated AI

Follow [PocketIC setup](../test/pocketic/README.md) to verify the binary, set
`POCKET_IC_BIN` and install the locked Node dependencies. Use Node 24.
Run all eleven with `node test/pocketic/examples.cjs` or append a case below.
The launcher creates a loopback gateway and a fresh canister per case, runs
each Ruby script in a separate process and tears down the instance on exit.
Setup writes are confined to that instance. Each success prints PASS.

| Case | Behavior and expected result |
| --- | --- |
| [pocketic/counter](pocketic/counter.rb) | One increment, two waits by the same request ID and a verified final count |
| [pocketic/batch](pocketic/batch.rb) | Read-only mixed batch with a missing method at index 1 and a separate cancelled batch |
| [pocketic/subnet](pocketic/subnet.rb) | Read-only certified membership and ranges checked against local topology |
| [pocketic/async](pocketic/async.rb) | Read the counter and cancel a second query, then close the worker pool |
| [pocketic/signed](pocketic/signed.rb) | Sign offline, submit once and verify the counter reply without logging the envelope |
| [pocketic/typed_async](pocketic/typed_async.rb) | Compare a typed asynchronous query with its synchronous result |
| [pocketic/signed_update](pocketic/signed_update.rb) | Sign an increment offline, reserve a private record and check for a verified reply |
| [pocketic/signed_recovery](pocketic/signed_recovery.rb) | Pass a signed status request through a pipe to another process |
| [pocketic/import](pocketic/import.rb) | Create a local canister, upload an empty module as a new snapshot, read it back, resume and explicitly delete it without restoring |
| [ai/chat](ai/chat.rb) | Two mock updates. The caller preserves the order of Chinese messages |
| [ai/tools](ai/tools.rb) | Two mock updates. Check the tool name and return a fixed result with its original ID |

If a script reports a missing port or ID, use the launcher instead of running
the Ruby file alone. Never replace its local trust root with a public status response.
The [mock application](../test/pocketic/ai.mo) has its own [DID](ai/ai.did).
It performs no inference and executes no tools. See the [AI notes](../docs/sdk-guide.md#ai-applications)
before substituting a backend.
