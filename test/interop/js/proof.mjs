import { readFileSync } from 'node:fs';
import { Certificate } from '@icp-sdk/core/agent';
import { Principal } from '@icp-sdk/core/principal';
const [root, bytes, clock] = JSON.parse(readFileSync(0, 'utf8'));
const agent = clock === null ? undefined : {
  getTimeDiffMsecs: () => clock / 1e6 - Date.now(),
  hasSyncedTime: () => true,
  syncTime: () => { throw Error("Offline clock"); },
};
const [rootKey, certificate] = [root, bytes].map(hex => Uint8Array.from(Buffer.from(hex, 'hex')));
const principal = {canisterId: Principal.fromText('aaaaa-aa')};
try {
  await Certificate.create({certificate, rootKey, principal, agent});
  console.log(true);
} catch (error) {
  console.log(false);
}
