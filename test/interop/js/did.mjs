// Compare the wire IDs independently of the JS/Ruby numeric key spelling.
import { IDL } from '@icp-sdk/core/candid';
import assert from 'node:assert/strict';

const type = IDL.Record({ _7_: IDL.Nat, _4736615_: IDL.Text });
const value = { _7_: 42n, _4736615_: 'ok' };
const encoded = Buffer.from(IDL.encode([type], [value])).toString('hex');
console.log(encoded);
if (process.argv[2]) {
  const bytes = Buffer.from(process.argv[2], 'hex');
  assert.deepEqual(IDL.decode([type], bytes), [value]);
}
