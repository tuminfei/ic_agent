const { PocketIc, PocketIcServer } = require('@dfinity/pic');
const { spawnSync } = require('node:child_process');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');

async function run() {
  const profile = process.env.IC_PROFILE || process.env.IC_UPLOAD_PROFILE;
  // The full multi-subnet lifecycle includes import, restore and recovery.
  // Its outer watchdog is separate from each SDK operation's deadline.
  const ttl = profile ? 3600 : process.env.IC_DEPLOY === '1' ? 300 : 120;
  const server = await PocketIcServer.start({ttl});
  try {
    const multi = process.env.IC_SUBNETS === '1';
    const pic = await PocketIc.create(server.getUrl(), multi ? {application: [{state: {type: 'new'}}, {state: {type: 'new'}}]} : {});
    try {
      await pic.setTime(new Date());
      const topology = await pic.getTopology();
      const canisterId = await pic.createCanister(multi ? {targetSubnetId: topology[0].id} : {});
      await pic.installCode({canisterId, wasm: readFileSync(join(__dirname, 'counter.wasm'))});
      const port = await pic.makeLive({httpGateway: {ipAddr: '127.0.0.1'}});
      const command = process.env.IC_TYPED_PROFILE && process.env.IC_PEAK_RSS === '1'
        ? ['/usr/bin/time', '-l', 'bundle'] : ['bundle'];
      const result = spawnSync(command[0], [...command.slice(1), 'exec', 'ruby', join(__dirname, 'counter.rb'), String(port), canisterId.toText(), ...topology.map(s => s.id.toText())],
        {stdio: 'inherit', timeout: profile ? 3500000 : (ttl - 30) * 1000});
      if (result.error) throw result.error;
      if (result.status !== 0) throw Error('Counter contract failed');
    } finally {
      await pic.tearDown();
    }
  } finally {
    await server.stop();
  }
}

(async () => {await run(); await run();})().catch(e => { console.error(e.message); process.exitCode = 1; });
