// The same encryption as the phone app (lib/data/e2e.dart, big_files.dart), with the browser's own crypto.
const S = crypto.subtle;
const te = new TextEncoder(), td = new TextDecoder();

export const b64u = (b) => b64(b).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
export const b64 = (b) => {
  b = new Uint8Array(b);
  let s = '';
  for (let i = 0; i < b.length; i += 8192) s += String.fromCharCode(...b.subarray(i, i + 8192));
  return btoa(s);
};
/** Either kind of base64, with or without padding. */
export const unb64 = (s) => Uint8Array.from(atob(String(s).replace(/-/g, '+').replace(/_/g, '/').replace(/=+$/, '')), (c) => c.charCodeAt(0));
export const cat = (...a) => {
  const out = new Uint8Array(a.reduce((n, x) => n + x.byteLength, 0));
  let i = 0;
  for (const x of a) out.set(new Uint8Array(x.buffer ?? x, x.byteOffset ?? 0, x.byteLength), i), (i += x.byteLength);
  return out;
};
export const random = (n) => crypto.getRandomValues(new Uint8Array(n));
export const newId = () => b64u(random(12));

const X = { name: 'X25519' };
const PKCS8 = unb64('MC4CAQAwBQYDK2VuBCIEIA'); // what comes before the 32 bytes of a private key
const pubKey = (raw) => S.importKey('raw', raw, X, false, []);
const dh = async (priv, raw) => new Uint8Array(await S.deriveBits({ ...X, public: await pubKey(raw) }, priv, 256));
const aes = (raw, use) => S.importKey('raw', raw, 'AES-GCM', false, use);

export async function supported() {
  try {
    await S.generateKey(X, false, ['deriveBits']);
    return typeof DecompressionStream === 'function' && !!navigator.locks;
  } catch {
    return false;
  }
}

export async function pair() {
  const k = await S.generateKey(X, false, ['deriveBits']);
  return { priv: k.privateKey, pub: new Uint8Array(await S.exportKey('raw', k.publicKey)) };
}

/** My identity, from its 32 secret bytes. They can't be read back from the key. */
export async function identity(seed) {
  const priv = await S.importKey('pkcs8', cat(PKCS8, seed), X, false, ['deriveBits']);
  const nine = new Uint8Array(32);
  nine[0] = 9;
  return { priv, pub: await dh(priv, nine) };
}

async function hkdf(secret, salt, info, use) {
  const k = await S.importKey('raw', secret, 'HKDF', false, ['deriveKey']);
  return S.deriveKey({ name: 'HKDF', hash: 'SHA-256', salt, info: te.encode(info) }, k, { name: 'AES-GCM', length: 256 }, false, use);
}

/** A message for the holder of `to` (raw public key). */
export async function seal(me, plain, to) {
  const eph = await pair();
  const key = await hkdf(cat(await dh(eph.priv, to), await dh(me.priv, to)), cat(eph.pub, me.pub, to), 'baatly-msg-v1', ['encrypt']);
  const n = random(12);
  const box = new Uint8Array(await S.encrypt({ name: 'AES-GCM', iv: n }, key, te.encode(JSON.stringify(plain))));
  return JSON.stringify({ v: 1, e: b64u(eph.pub), n: b64u(n), c: b64u(box.subarray(0, -16)), m: b64u(box.subarray(-16)) });
}

export async function open(me, body, from) {
  const j = JSON.parse(body);
  if (j.v !== 1) throw new Error('unknown version');
  const eph = unb64(j.e);
  const key = await hkdf(cat(await dh(me.priv, eph), await dh(me.priv, from)), cat(eph, from, me.pub), 'baatly-msg-v1', ['decrypt']);
  return JSON.parse(td.decode(await S.decrypt({ name: 'AES-GCM', iv: unb64(j.n) }, key, cat(unb64(j.c), unb64(j.m)))));
}

/** What the phone sealed for this browser when it was linked. */
export async function openBox(mine, eph, box) {
  const key = await hkdf(await dh(mine.priv, eph), cat(eph, mine.pub), 'baatly-web-v1', ['decrypt']);
  return JSON.parse(td.decode(await S.decrypt({ name: 'AES-GCM', iv: box.subarray(0, 12) }, key, box.subarray(12))));
}

// ------------------------------------------------------------------ linking by number
const ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
export const newCode = () => [...random(8)].map((x) => ALPHABET[x % 32]).join('');
/** Lets the phone check that this key belongs to the browser showing `code`, without the server knowing the code. */
export async function tagOf(code, pub) {
  const p = b64u(pub);
  const base = await S.importKey('raw', te.encode(code), 'PBKDF2', false, ['deriveBits']);
  const k = await S.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt: te.encode('baatly-web:' + p), iterations: 200000 }, base, 256);
  const mac = await S.importKey('raw', k, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return b64u(await S.sign('HMAC', mac, te.encode(p)));
}

// ------------------------------------------------------------------ files
/** nonce, cipher, tag in one piece: files up to 16 MB, and history from the phone. */
export async function lock(data) {
  const key = random(32), n = random(12);
  return { key, blob: cat(n, new Uint8Array(await S.encrypt({ name: 'AES-GCM', iv: n }, await aes(key, ['encrypt']), data))) };
}
export async function unlock(blob, key) {
  blob = new Uint8Array(blob);
  return S.decrypt({ name: 'AES-GCM', iv: blob.subarray(0, 12) }, await aes(key, ['decrypt']), blob.subarray(12));
}
export const PIECE = 8 * 1024 * 1024;
const count = (i) => {
  const n = new Uint8Array(12);
  new DataView(n.buffer).setUint32(8, i);
  return n;
};
/** Bigger files: pieces of 8 MB, each with its number. */
export async function pieces(key) {
  const k = await aes(key, ['encrypt', 'decrypt']);
  return {
    lock: (data, i) => S.encrypt({ name: 'AES-GCM', iv: count(i) }, k, data),
    unlock: (data, i) => S.decrypt({ name: 'AES-GCM', iv: count(i) }, k, data),
  };
}

export const gunzip = async (data) => new Uint8Array(await new Response(new Blob([data]).stream().pipeThrough(new DecompressionStream('gzip'))).arrayBuffer());

/** For what is kept in this browser. */
export const vaultKey = (raw) => aes(raw, ['encrypt', 'decrypt']);
export async function put(vault, value) {
  const n = random(12);
  return { n, c: await S.encrypt({ name: 'AES-GCM', iv: n }, vault, te.encode(JSON.stringify(value))) };
}
export const take = async (vault, box) => JSON.parse(td.decode(await S.decrypt({ name: 'AES-GCM', iv: box.n }, vault, box.c)));
