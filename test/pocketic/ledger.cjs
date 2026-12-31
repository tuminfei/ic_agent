// Official ledger-suite-icrc-2026-12-29. Only the disposable instance created here receives calls.
const { PocketIc, PocketIcServer } = require('@dfinity/pic');
const { IDL: T } = require('@icp-sdk/core/candid');
const { Principal } = require('@icp-sdk/core/principal');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { createHash } = require('node:crypto');
const { execFileSync } = require('node:child_process');
const { strict: assert } = require('node:assert');
const wasm = readFileSync(join(process.argv[2], 'ic-icrc1-ledger.wasm.gz'));
assert.equal(createHash('sha256').update(wasm).digest('hex'), 'cfc4e24478bb17ac3da8a984edbcb333ff5b0f2fadb4364cd58b825edbb7516d');
const Account = T.Record({owner: T.Principal});
const Args = T.Variant({Init: T.Record({
  minting_account: Account, transfer_fee: T.Nat, token_name: T.Text, token_symbol: T.Text,
  initial_balances: T.Vec(T.Tuple(Account, T.Nat)), metadata: T.Vec(T.Empty),
  archive_options: T.Record({num_blocks_to_archive: T.Nat64, trigger_threshold: T.Nat64,
    controller_id: T.Principal, node_max_memory_size_bytes: T.Opt(T.Nat64)})
})});
async function run(pic) {
  await pic.setTime(new Date());
  const sender = Principal.fromUint8Array(Uint8Array.of(1, 2));
  const canisterId = await pic.createCanister();
  await pic.addCycles(canisterId, 100_000_000_000_000n);
  const arg = T.encode([Args], [{Init: {
    minting_account: {owner: sender}, transfer_fee: 10n, token_name: 'Local', token_symbol: 'LOC',
    initial_balances: [], metadata: [], archive_options: {controller_id: sender, trigger_threshold: 3n,
      num_blocks_to_archive: 2n, node_max_memory_size_bytes: [550n]}
  }}]);
  await pic.installCode({canisterId, wasm, arg});
  const transfer = T.encode([T.Record({to: Account, amount: T.Nat})], [{to: {owner: canisterId}, amount: 100n}]);
  for (let i = 0; i < 12; i++) {
    const res = await pic.updateCall({sender, canisterId, method:'icrc1_transfer', arg:transfer});
    assert.equal(T.decode([T.Variant({Ok:T.Nat, Err:T.Reserved})], res)[0].Ok, BigInt(i));
    await pic.tick(12);
  }
  const archives = await pic.queryCall({sender, canisterId, method:'icrc3_get_archives',
    arg:T.encode([T.Record({from:T.Opt(T.Principal)})], [{from:[]}])});
  const ids = T.decode([T.Vec(T.Record({canister_id:T.Principal}))], archives)[0].map(a => a.canister_id.toText());
  console.log('Official archives', ids.length);
  assert(new Set(ids).size >= 2);
  const port = await pic.makeLive({httpGateway: {ipAddr:'127.0.0.1'}});
  execFileSync('bundle', ['exec','ruby',join(__dirname,'ledger.rb'),String(port),canisterId.toText(),...ids], {stdio:'inherit'});
}
(async () => {
  const server = await PocketIcServer.start();
  try {
    const pic = await PocketIc.create(server.getUrl());
    try { await run(pic); } finally { await pic.tearDown(); }
  } finally { await server.stop(); }
})().catch(e => { console.error(e.message.slice(0, 500)); process.exitCode = 1; });
