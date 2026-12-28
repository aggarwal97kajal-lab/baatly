// What the phone app wrote (test/web_link_test.dart printed it) must open in the browser.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import * as C from '../public/js/crypto.js';

const read = (f) => JSON.parse(readFileSync(new URL(f, import.meta.url), 'utf8'));
const v = read('../../test/web_vectors.json'), p = read('./from_phone.json');

test('a message, the login box and history from the phone', async () => {
  const a = await C.identity(C.unb64(v.seedA));
  assert.equal(C.b64u(a.pub), v.pubA);
  assert.deepEqual(await C.open(a, p.sealed, C.unb64(v.pubB)), { t: 'Theek hai 🙏' });
  assert.deepEqual(await C.openBox(a, C.unb64(p.eph), C.unb64(p.box)), { uid: 'me' });
  assert.equal(new TextDecoder().decode(await C.gunzip(await C.unlock(C.unb64(p.blob), C.unb64(v.key)))), '{"m":{}}');
  await assert.rejects(C.open(a, p.sealed, C.unb64(v.pubA)));
});
