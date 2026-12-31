// Install the two pinned upstream modules in disposable local state only.
const { PocketIc, PocketIcServer } = require('@dfinity/pic');
const { execFileSync } = require('node:child_process');
const { readFileSync } = require('node:fs');
const { join } = require('node:path');
const { gunzipSync } = require('node:zlib');
const { createHash } = require('node:crypto');

const pins = {
  legacy: 'aa4d4bf302178a281b7590e2bf8a275fbcfb3a17ba0eb27bd04429124d06edb0',
  static_site: '922fd3ac8b98584912af8f50898aad8cad395674edbf6d2ac6ea3ebab703eed6'
};
const hash = b => createHash('sha256').update(b).digest('hex');

async function main() {
  const { IDL } = await import('@icp-sdk/core/candid');
  const server = await PocketIcServer.start({ttl: 240});
  try {
    const pic = await PocketIc.create(server.getUrl());
    try {
      await pic.setTime(new Date());
      const port = await pic.makeLive({httpGateway: {ipAddr: '127.0.0.1'}});
      for (const [profile, digest] of Object.entries(pins)) {
        const file = readFileSync(join(process.argv[2], profile + '.gz'));
        if (hash(file) !== digest) throw Error('Wrong module');
        const wasm = gunzipSync(file);
        const canisterId = await pic.createCanister();
        await pic.installCode({canisterId, wasm, arg: IDL.encode([IDL.Null], [null])});
        const blob = IDL.Vec(IDL.Nat8);
        const text = IDL.Text;
        const base = {key: text, content_type: text, content: blob};
        const legacy = profile === 'legacy';
        const fields = legacy ? {content_encoding: text, sha256: IDL.Opt(blob)} : {headers: IDL.Vec(IDL.Tuple(text,text))};
        const method = legacy ? 'store' : 'upload_asset';
        const factory = () => IDL.Service({[method]: IDL.Func([IDL.Record({...base,...fields})], legacy ? [] : [blob], [])});
        await pic.createActor({idlFactory: factory, canisterId})[method]({
          key:'/probe.txt', content_type:'text/plain', content:Buffer.from('hello'),
          content_encoding:'identity', sha256:[], headers:[]
        });
        if (!legacy) {
          const nat = IDL.Nat64;
          const session = {session_id:nat};
          const start = IDL.Variant({Started:IDL.Record(session), Busy:IDL.Record({owner:IDL.Principal,idle_for_secs:nat})});
          const create = IDL.Record({key:text,content_type:text,headers:fields.headers});
          const set = IDL.Record({key:text,encoding:IDL.Variant({Identity:IDL.Null}),chunk_ids:IDL.Vec(nat),
            sha256:blob,chunk_sha256:IDL.Vec(blob)});
          const ops = IDL.Vec(IDL.Variant({CreateAsset:create,SetAssetContent:set}));
          const sync = pic.createActor({canisterId,idlFactory:() => IDL.Service({
            start_sync:IDL.Func([], [start], []),
            upload_chunks:IDL.Func([IDL.Record({...session,chunks:IDL.Vec(blob)})],[IDL.Vec(nat)],[]),
            execute_operations:IDL.Func([IDL.Record({...session,operations:ops,is_final:IDL.Bool})],[IDL.Opt(blob)],[])
          })});
          const {Started} = await sync.start_sync();
          const chunks = [Buffer.from('hel'),Buffer.from('lo')];
          const chunk_ids = await sync.upload_chunks({...Started,chunks});
          const digest = b => createHash('sha256').update(b).digest();
          const key = '/parts.txt';
          await sync.execute_operations({...Started,is_final:true,operations:[
            {CreateAsset:{key,content_type:'text/plain',headers:[]}},
            {SetAssetContent:{key,encoding:{Identity:null},chunk_ids,sha256:digest(Buffer.concat(chunks)),chunk_sha256:chunks.map(digest)}}
          ]});
        }
        execFileSync('bundle', ['exec', 'ruby', join(__dirname,'assets.rb'), String(port), canisterId.toText(), profile, hash(wasm)],
          {stdio:'inherit',timeout:90000, env:{...process.env,NO_PROXY:'127.0.0.1',no_proxy:'127.0.0.1'}});
      }
    } finally { await pic.tearDown(); }
  } finally { await server.stop(); }
}
main().catch(e => { console.error(e.message); process.exitCode = 1; });
