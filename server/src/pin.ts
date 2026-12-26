import setupWasm from 'argon2id/lib/setup.js';
import noSimd from '../node_modules/argon2id/dist/no-simd.wasm';
import simd from '../node_modules/argon2id/dist/simd.wasm';
import type { Env } from './util';

/**
 * PIN hashes. Argon2id with OWASP's settings (19 MiB, 2 passes), plus a secret that
 * isn't in the database: a 6-digit PIN has only a million values, so without that a
 * stolen database could be guessed with any algorithm.
 *   a2p$… Argon2id + secret   a2$… Argon2id   (no prefix) old PBKDF2, upgraded at next use
 */
const enc = new TextEncoder();
const b64 = (u: Uint8Array) => btoa(String.fromCharCode(...u));

async function argon(pin: string, salt: string, secret?: Uint8Array) {
  const load = (m: WebAssembly.Module) => async (i: WebAssembly.Imports) => ({ instance: await WebAssembly.instantiate(m, i) }) as never;
  // A fresh one each time: its memory is released afterwards instead of staying with the server.
  const hash = await setupWasm(load(simd), load(noSimd));
  return b64(hash({ password: enc.encode(pin), salt: enc.encode(salt), parallelism: 1, passes: 2, memorySize: 19456, tagLength: 32, ...(secret ? { secret } : {}) }));
}

async function pepper(env: Env): Promise<Uint8Array | undefined> {
  if (!env.SERVER_SECRET) return undefined;
  return new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(`pin:${env.SERVER_SECRET}`)));
}

/** The old way; still used to check PINs set before. */
export async function pbkdf2(pin: string, salt: string) {
  const key = await crypto.subtle.importKey('raw', enc.encode(pin), 'PBKDF2', false, ['deriveBits']);
  return b64(new Uint8Array(await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt: enc.encode(salt), iterations: 100_000 }, key, 256)));
}

export async function hashPin(env: Env, pin: string, salt: string) {
  const s = await pepper(env);
  return `${s ? 'a2p' : 'a2'}$${await argon(pin, salt, s)}`;
}

export const isCurrent = (env: Env, hash: string) => hash.startsWith(env.SERVER_SECRET ? 'a2p$' : 'a2$');

function same(a: string, b: string) {
  let d = a.length ^ b.length;
  for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ (b.charCodeAt(i) || 0);
  return d === 0;
}

export async function pinMatches(env: Env, pin: string, salt: string, hash: string) {
  if (hash.startsWith('a2p$')) return same(`a2p$${await argon(pin, salt, await pepper(env))}`, hash);
  if (hash.startsWith('a2$')) return same(`a2$${await argon(pin, salt)}`, hash);
  return same(await pbkdf2(pin, salt), hash);
}
