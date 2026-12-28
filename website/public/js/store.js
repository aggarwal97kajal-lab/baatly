import { b64, put, random, take, unb64, vaultKey } from './crypto.js';

// Everything kept in this browser is encrypted. "Stay logged in": the key is kept too, in a form that
// scripts can't read out. Otherwise it lives in this tab only, and what is left behind can't be read.
let db, vault;
const DB = 'baatly';

const done = (r) => new Promise((ok, no) => ((r.onsuccess = () => ok(r.result)), (r.onerror = () => no(r.error))));
async function base() {
  if (db) return db;
  const r = indexedDB.open(DB, 1);
  r.onupgradeneeded = () => r.result.createObjectStore('kv');
  db = await done(r);
  db.onversionchange = () => (db.close(), (db = null));
  return db;
}
const box = async (mode) => (await base()).transaction('kv', mode).objectStore('kv');

/** Is there something here that this tab may open? */
export async function unlockStore() {
  try {
    vault = await done((await box('readonly')).get('#vault'));
    if (!vault) {
      const s = sessionStorage.getItem('v');
      vault = s ? await vaultKey(unb64(s)) : null;
    }
    return !!vault;
  } catch {
    return false;
  }
}

export async function newStore(stay) {
  await wipe();
  const raw = random(32);
  vault = await vaultKey(raw);
  if (stay) await done((await box('readwrite')).put(vault, '#vault'));
  else sessionStorage.setItem('v', b64(raw));
  raw.fill(0);
}

export async function wipe() {
  vault = null;
  try {
    sessionStorage.clear();
  } catch {}
  await done((await box('readwrite')).clear());
}

export async function get(key) {
  const b = await done((await box('readonly')).get(key));
  return b ? take(vault, b) : undefined;
}

/** Several at once, all or nothing. `undefined` removes one. */
export async function write(entries) {
  if (!vault) return;
  const v = vault;
  const sealed = await Promise.all(entries.map(async ([k, x]) => [k, x === undefined ? undefined : await put(v, x)]));
  if (!vault) return; // logged out meanwhile
  const st = await box('readwrite');
  for (const [k, x] of sealed) x === undefined ? st.delete(k) : st.put(x, k);
  await new Promise((ok, no) => ((st.transaction.oncomplete = ok), (st.transaction.onerror = st.transaction.onabort = () => no(st.transaction.error))));
}

/** All that start with `prefix`. */
export async function all(prefix) {
  const st = await box('readonly');
  const range = IDBKeyRange.bound(prefix, prefix + '\uffff');
  const [keys, vals] = await Promise.all([done(st.getAllKeys(range)), done(st.getAll(range))]);
  const v = vault;
  return Promise.all(keys.map(async (k, i) => [k, await take(v, vals[i])]));
}
