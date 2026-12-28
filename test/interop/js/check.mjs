import { readFileSync } from 'node:fs';
import { Ed25519KeyIdentity } from '@icp-sdk/core/identity';
import { Secp256k1KeyIdentity } from '@icp-sdk/core/identity/secp256k1';
import { requestIdOf } from '@icp-sdk/core/agent';
import { IDL } from '@icp-sdk/core/candid';
import { createPublicKey, verify } from 'node:crypto';
const {type, key, arg, ruby} = JSON.parse(readFileSync(0, 'utf8'));
const Klass = type === 'ed25519' ? Ed25519KeyIdentity : Secp256k1KeyIdentity;
const identity = Klass.fromSecretKey(Uint8Array.from(Buffer.from(key, 'hex')));
const publicKey = createPublicKey({key: Buffer.from(identity.getPublicKey().toDer()), format: 'der', type: 'spki'});
const check = message => verify(type === 'ed25519' ? null : 'sha256', Buffer.from(message),
  {key: publicKey, dsaEncoding: 'ieee-p1363'}, Buffer.from(ruby, 'hex'));
if (!check('ic-agent-ruby-fixture') || check('ic-agent-ruby-modified')) throw Error('Ruby signature mismatch');
const hex = value => Buffer.from(value).toString('hex');
const signature = await identity.sign(new TextEncoder().encode('ic-agent-ruby-fixture'));
const [decoded] = IDL.decode([IDL.Text], Buffer.from(arg, 'hex'));
if (decoded !== '测试') throw Error('Candid mismatch');
const request = { request_type: 'query', sender: identity.getPrincipal(),
                  ingress_expiry: 127n, arg: Uint8Array.from(Buffer.from(arg,'hex')) };
console.log(JSON.stringify({sender: identity.getPrincipal().toText(), signature: hex(signature),
  arg: hex(IDL.encode([IDL.Text], ['测试'])), requestId: hex(requestIdOf(request))}));
