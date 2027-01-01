# Ruby SDK examples

Start with the [SDK guide](../docs/sdk-guide.md) or return to the [project README](../README.md).
Run commands from the v1.15.0 development checkout with CRuby 3.4 or later and the frozen bundle.
No wallets, private keys, model downloads or production credentials are needed.

## Offline

Run all 107 offline examples with `bundle exec ruby test/examples.rb`. For one example use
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
Run all 13 PocketIC examples with `node test/pocketic/examples.cjs` or append a case below.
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

## Public services and recovery in 1.9.0

The offline cases use [synthetic responses](public_fixture.rb). No tokens,
wallets, paid RPC or model credits are required.

| Case under offline/ | What to check |
| --- | --- |
| [discovery](offline/discovery.rb) | ckWBTC uses Ethereum and ckBTC uses Bitcoin. |
| [ckusdt](offline/ckusdt.rb) | Read integer balances with ledger precision. |
| [history](offline/history.rb) | Read an ICP Index page with a page limit. |
| [ckbtc](offline/ckbtc.rb) | Distinguish Bitcoin, Minter and ledger fees. |
| [ckerc20](offline/ckerc20.rb) | Cross-check the contract, token and gas ledgers. |
| [cksol](offline/cksol.rb) | Check the deposit ID without submitting a withdrawal. |
| [proxy](offline/proxy.rb) | Reject stale, inconsistent, expensive or oversized results. |

Run `node test/pocketic/examples.cjs pocketic/typed_recovery` for the
[second-process status check](pocketic/typed_recovery.rb). Both processes use
the same anonymous identity on a disposable instance. For a Rails job, persist
the network, caller, target, method, DID digest and request ID before enqueuing
a status-only job. Recreate the agent from the same credential provider.
Check the caller and DID digest before resuming. Retries may only read status.
For [mock AI tools](ai/tools.rb), require explicit user approval before a
side effect, bind it to the tool ID and arguments, and persist its receipt.
Never put a signing key or signed envelope in job arguments.

## New in 1.10.0

Run `bundle exec ruby test/examples.rb` for the offline cases. The
[portfolio](offline/portfolio.rb), [Bitcoin deposits](offline/btc_deposits.rb),
[gas](offline/eth_fees.rb), [Dogecoin minimum](offline/doge_minimum.rb) and
[proposal](offline/proposal.rb) use synthetic replies. [XRC](offline/xrc_quote.rb)
and [EVM logs](offline/evm_logs.rb) only prepare proxy inputs. The [tool
policy](offline/structured_tool.rb) validates a synthetic response.

The [worker replay](offline/resume_job.rb) uses a simulated repository and
status replies. In Rails, load [the job](rails/resume_update_job.rb) with
Active Job loaded and set `Rails.application.config.x.ic_recovery` to a
`ResumeUpdate` with a durable repository, original actor and recovery key.
Use an atomic conditional terminal write. The optional `ruby -Ilib test/active_job.rb`
exercise requires Active Job outside the SDK bundle.

Run `node test/pocketic/examples.cjs` for the 13 loopback examples after
[PocketIC setup](../test/pocketic/README.md). The new [certified block
example](pocketic/certified_transactions.rb) uses a local ledger and two
archive canisters with synthetic block data.

## New in 1.11.0

The following examples use synthetic data or build requests locally. No funds or cycles are spent.

- [Asset capabilities](offline/asset_capabilities.rb)
- [Bitcoin balance](offline/bitcoin_balance.rb)
- [Bitcoin fees](offline/bitcoin_fees.rb)
- [Bitcoin headers](offline/bitcoin_headers.rb)
- [Bitcoin utxos](offline/bitcoin_utxos.rb)
- [Chat plan](offline/chat_plan.rb)
- [Evm block](offline/evm_block.rb)
- [Evm receipt](offline/evm_receipt.rb)
- [Http proof](offline/http_proof.rb)
- [Log budget](offline/log_budget.rb)
- [Nns page](offline/nns_page.rb)
- [Pool stats](offline/pool_stats.rb)
- [Sns list](offline/sns_list.rb)
- [Solana balance](offline/solana_balance.rb)
- [Solana status](offline/solana_status.rb)


## New in 1.13.0

These offline programs use synthetic inputs and never submit requests.

- [batch cancelled](offline/batch_cancelled.rb)
- [btc reorg](offline/btc_reorg.rb)
- [btc tip](offline/btc_tip.rb)
- [ckbtc pending](offline/ckbtc_pending.rb)
- [context limit](offline/context_limit.rb)
- [did drift](offline/did_drift.rb)
- [ethereum ledgers](offline/ethereum_ledgers.rb)
- [evm fee history](offline/evm_fee_history.rb)
- [generate types](offline/generate_types.rb)
- [governance cursor](offline/governance_cursor.rb)
- [key plan](offline/key_plan.rb)
- [ledger spool](offline/ledger_spool.rb)
- [legacy profile](offline/legacy_profile.rb)
- [metrics summary](offline/metrics_summary.rb)
- [model output](offline/model_output.rb)
- [range budget](offline/range_budget.rb)
- [site profile](offline/site_profile.rb)
- [solana account](offline/solana_account.rb)
- [solana slot](offline/solana_slot.rb)
- [wallet preview](offline/wallet_preview.rb)

## New in 1.12.0

These 20 offline checks use local files, synthetic replies or invalid inputs.
They do not establish a live identity, authorize a transfer or contact a model.
The [Rails import job](rails/import_block_job.rb) is a separate integration example.

| Script | Expected behavior |
| --- | --- |
| [ai_cancel](offline/ai_cancel.rb) | Stop new chat turns |
| [ai_session](offline/ai_session.rb) | Reserve cycles before chat |
| [asset_chunks](offline/asset_chunks.rb) | Count chunks for a local file |
| [asset_manifest](offline/asset_manifest.rb) | Compare a directory with supplied digests |
| [blob_budget](offline/blob_budget.rb) | Enforce the blob byte budget |
| [consent_arguments](offline/consent_arguments.rb) | Build consent arguments without a payment |
| [did_changes](offline/did_changes.rb) | Compare service methods |
| [did_inventory](offline/did_inventory.rb) | Read local method names |
| [gateway_budget](offline/gateway_budget.rb) | Reject zero calls |
| [gateway_unsigned](offline/gateway_unsigned.rb) | Require query verification |
| [identity_attributes](offline/identity_attributes.rb) | Reject untrusted sender data |
| [portfolio_balances](offline/portfolio_balances.rb) | Keep integer balances in order |
| [portfolio_errors](offline/portfolio_errors.rb) | Keep failed row indices |
| [route_limits](offline/route_limits.rb) | Inspect route capacity |
| [route_shutdown](offline/route_shutdown.rb) | Close routes explicitly |
| [settings_preview](offline/settings_preview.rb) | Preview changes to settings |
| [sync_checkpoint](offline/sync_checkpoint.rb) | Reject an invalid cursor |
| [sync_network](offline/sync_network.rb) | Reject a mismatched stream |
| [visibility_preview](offline/visibility_preview.rb) | Inspect visibility settings |
| [wallet_permission](offline/wallet_permission.rb) | Check signer permissions |

## New in 1.14.0

All ten examples run offline. Provider and bridge responses are synthetic.

- [Agent policy](offline/agent_policy.rb)
- [Account identity](offline/account_identity.rb)
- [Wallet denial](offline/wallet_denial.rb)
- [Diagnostic fields](offline/diagnostic_fields.rb)
- [Test chains](offline/test_chains.rb)
- [Bridge observation](offline/bridge_observation.rb)
- [Schnorr public plan](offline/schnorr_public_plan.rb)
- [Vetkd public plan](offline/vetkd_public_plan.rb)
- [Generated async](offline/generated_async.rb)
- [Rpc providers](offline/rpc_providers.rb)


## New in 1.15.0

All 20 additions use synthetic data or local operations. Choose an example
under `offline/` and run it with `bundle exec ruby examples/offline/NAME.rb`.

- Transport and actors — `response_limit`, `bounded_pool`, `oversize_update`, `compiled_actor`.
- Update recovery — `durable_receipt`, `duplicate_job`, `recovery_rollback`.
- Discovery and wallets — `icrc10_discovery`, `wallet_scope`, `wallet_revoke`.
- Model sessions — `ai_capabilities`, `ai_resume`, `ai_revision`, `ai_pending`, `nested_output`, `ai_tool_policy`.
- Assets and RPC — `erc20_binding`, `ledger_standards`, `strict_rpc_budget`, `asset_tempfile`.

The separate 13 loopback examples require the pinned PocketIC binary.
