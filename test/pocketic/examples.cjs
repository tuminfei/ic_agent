const { PocketIc, PocketIcServer } = require('@dfinity/pic');
const { spawnSync } = require('node:child_process');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');

async function run() {
  const cases = ['pocketic/counter', 'pocketic/batch', 'pocketic/subnet', 'pocketic/async', 'pocketic/signed', 'pocketic/import', 'pocketic/typed_async', 'pocketic/signed_update', 'pocketic/signed_recovery', 'pocketic/typed_recovery', 'pocketic/certified_transactions', 'ai/chat', 'ai/tools'];
  const names = process.argv.slice(2);
  if (names.some(n => !cases.includes(n))) throw Error('Unknown example');
  const server = await PocketIcServer.start({ttl: 600});
  try {
    const pic = await PocketIc.create(server.getUrl());
    try {
      await pic.setTime(new Date());
      const [subnet] = await pic.getTopology();
      const port = await pic.makeLive({httpGateway:{ipAddr:'127.0.0.1'}});
      for (const name of names.length ? names : cases) {
        const canisterId = await pic.createCanister({targetSubnetId:subnet.id});
        const file = name.startsWith('ai/') ? 'ai.wasm' : 'counter.wasm';
        if (name === 'pocketic/certified_transactions') {
          const { IDL } = await import('@icp-sdk/core/candid');
          const vector = require('./archive_vector.json').map(hex => Uint8Array.from(Buffer.from(hex, 'hex')));
          const blob = IDL.Vec(IDL.Nat8);
          const install = async (id, left, right) => pic.installCode({
            canisterId: id, wasm: readFileSync(join(__dirname, 'archives.wasm')),
            arg: IDL.encode([IDL.Text, IDL.Text, blob, blob, blob], [left, right, ...vector])
          });
          const ids = [];
          for (const label of ['first', 'second']) {
            const archive = await pic.createCanister({targetSubnetId:subnet.id});
            await install(archive, label, '');
            ids.push(archive.toText());
          }
          await install(canisterId, ...ids);
        } else {
          await pic.installCode({canisterId, wasm:readFileSync(join(__dirname,file))});
        }
        const command = process.env.IC_EXAMPLES_INSTALLED === '1' ? ['ruby'] : ['bundle','exec','ruby'];
        const result = spawnSync(command[0], [...command.slice(1), join(__dirname,'../../examples',name+'.rb')], {
          stdio:'inherit', timeout:90000, env:{...process.env, NO_PROXY:'127.0.0.1,localhost',
            no_proxy:'127.0.0.1,localhost', EXAMPLE_PORT:String(port), EXAMPLE_ID:canisterId.toText(),
            EXAMPLE_SUBNET:subnet.id.toText()}
        });
        if (result.status !== 0) throw Error('Failed example '+name);
      }
    } finally { await pic.tearDown(); }
  } finally { await server.stop(); }
}

run().catch(e => { console.error(e.message); process.exitCode = 1; });
