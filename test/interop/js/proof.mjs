import { readFileSync } from 'node:fs';
import { Certificate } from '@icp-sdk/core/agent';
import { Principal } from '@icp-sdk/core/principal';
const [rootKey, certificate] = JSON.parse(readFileSync(0, 'utf8')).map(hex => Uint8Array.from(Buffer.from(hex, 'hex')));
const principal = {canisterId: Principal.fromText('aaaaa-aa')};
try {
  await Certificate.create({certificate, rootKey, principal});
  console.log(true);
} catch (error) {
  console.log(false);
}
