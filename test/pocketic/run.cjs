const { PocketIc, PocketIcServer } = require('@dfinity/pic');
const { spawnSync } = require('node:child_process');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');

async function run() {
  const server = await PocketIcServer.start({ttl: process.env.IC_PROFILE ? 3600 : 120});
  try {
    const pic = await PocketIc.create(server.getUrl());
    try {
      await pic.setTime(new Date());
      const canisterId = await pic.createCanister();
      await pic.installCode({canisterId, wasm: readFileSync(join(__dirname, 'counter.wasm'))});
      const port = await pic.makeLive({httpGateway: {ipAddr: '127.0.0.1'}});
      const result = spawnSync('bundle', ['exec', 'ruby', join(__dirname, 'counter.rb'), String(port), canisterId.toText(), (await pic.getTopology())[0].id.toText()],
        {stdio: 'inherit', timeout: process.env.IC_PROFILE ? 3500000 : 90000});
      if (result.status !== 0) throw Error('Counter contract failed');
    } finally {
      await pic.tearDown();
    }
  } finally {
    await server.stop();
  }
}

(async () => {await run(); await run();})().catch(e => { console.error(e.message); process.exitCode = 1; });
