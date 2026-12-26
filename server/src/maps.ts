import { Env, HttpError, b64url, fetchT, json, now } from './util';

/**
 * Ola Maps through this server, so its key never leaves it. The map view downloads
 * tiles without our login header, so the app first gets a link that carries a signed
 * pass (user + expiry) and works for map files only.
 */
const OLA = 'https://api.olamaps.io/';
const PASS_MS = 7 * 86400_000;

async function sign(env: Env, text: string) {
  const key = await crypto.subtle.importKey('raw', new TextEncoder().encode(`maps:${env.SERVER_SECRET}`), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return b64url(new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(text)))).slice(0, 32);
}

export const mapsConfigured = (env: Env) => !!(env.OLA_MAPS_KEY && env.SERVER_SECRET);

/** Logged in: where to load the map from. */
export async function mapPass(env: Env, origin: string, user: string): Promise<Response> {
  if (!mapsConfigured(env)) throw new HttpError(503, 'MAPS_OFF', 'Ola Maps is not set up.');
  const text = `${user}.${now() + PASS_MS}`;
  return json({ style: `${origin}/v1/maps/${text}.${await sign(env, text)}/tiles/vector/v1/styles/default-light-standard/style.json` });
}

/** GET /v1/maps/<user>.<expires>.<signature>/tiles/… */
export async function mapFile(env: Env, url: URL): Promise<Response> {
  const x = url.pathname.match(/^\/v1\/maps\/([\w-]+)\.(\d+)\.([\w-]{32})\/(tiles\/vector\/[\w\-./@%{}]+)$/);
  if (!x || !mapsConfigured(env)) throw new HttpError(404, 'NOT_FOUND');
  const [, user, exp, sig, path] = x;
  if (Number(exp) < now() || sig !== (await sign(env, `${user}.${exp}`))) throw new HttpError(403, 'PASS_EXPIRED');
  const up = new URL((env.OLA_BASE ?? OLA) + path);
  // Checked after URL parsing, so '..' can't lead anywhere else.
  if (!up.pathname.startsWith('/tiles/vector/')) throw new HttpError(404, 'NOT_FOUND');
  for (const [k, v] of url.searchParams) if (k !== 'api_key') up.searchParams.set(k, v);
  up.searchParams.set('api_key', env.OLA_MAPS_KEY!);
  const r = await fetchT(up.toString(), {}, 10_000);
  if (!r.ok) throw new HttpError(r.status === 404 ? 404 : 502, 'MAP_FAILED');
  const type = r.headers.get('content-type') ?? 'application/octet-stream';
  const headers = { 'content-type': type, 'cache-control': 'private, max-age=86400' };
  if (!type.includes('json')) return new Response(r.body, { headers });
  // Styles and tile lists hold links to Ola: point them here, without a key.
  const base = `${url.origin}/v1/maps/${user}.${exp}.${sig}/`;
  const text = (await r.text()).replaceAll(env.OLA_BASE ?? OLA, base).replace(/([?&])api_key=[^"&]*&?/g, '$1').replace(/[?&]"/g, '"');
  if (text.includes(env.OLA_MAPS_KEY!)) throw new HttpError(502, 'MAP_FAILED');
  return new Response(text, { headers });
}
