import { deliver, hubPush, signOutSockets } from './chat';
import { log } from './log';
import { blocked, limit } from './safety';
import { clientIp, Env, fromB64url, HttpError, json, normalisePhone, now, randomId, readJson, sha256Hex } from './util';

/**
 * BAATLY Web. The phone hands its key to the browser in a box only that browser can open: this
 * server passes the box on. From then on messages for the phone are also kept for the browser.
 */
type Ctx = { req: Request; env: Env; url: URL; later?: (p: Promise<unknown>) => void };
type Me = { id: string };
type Link = { id: string; secret: string; pub: string; tag: string | null; for_user: string | null; device: string; user_id: string | null; eph: string | null; box: string | null; expires_at: number };

/** One browser and one desktop app per person at the same time. */
type Spot = 'browser' | 'desktop';
const spotOf = (x: unknown): Spot => (x === 'desktop' ? 'desktop' : 'browser');
const QR_MS = 2 * 60_000;
const CODE_MS = 5 * 60_000;
const DAY = 86400_000;
const CHUNK_MAX = 10 * 1024 * 1024;

/** What a browser may do. The rest (number, PIN, keys, other logins, deleting the account) needs the phone. */
const ALLOWED: [string, RegExp][] = [
  ['GET', /^\/v1\/(me|me\/privacy|groups|inbox|ws)$/],
  ['GET', /^\/v1\/users\/[\w-]+(\/(photo|presence))?$/],
  ['GET', /^\/v1\/groups\/[\w-]+(\/photo|\/members\/[\w-]+\/photo)?$/],
  ['GET', /^\/v1\/media\/[\w-]+$/],
  ['GET', /^\/v1\/web\/sync\/\d+$/],
  ['GET', /^\/v1\/calls\/[\w-]+$/],
  ['GET', /^\/v1\/users\/find$/],
  ['GET', /^\/v1\/status\/(feed|mine|[\w-]+\/(body|views))$/],
  ['POST', /^\/v1\/status(\/[\w-]+\/(view|like))?$/],
  ['DELETE', /^\/v1\/status\/[\w-]+$/],
  ['GET', /^\/v1\/channels\/[\w-]+$/],
  ['POST', /^\/v1\/channels(\/[\w-]+\/(follow|posts|posts\/[\w-]+\/react))?$/],
  ['DELETE', /^\/v1\/channels\/[\w-]+(\/(follow|posts\/[\w-]+))?$/],
  ['GET', /^\/v1\/communities$/],
  ['POST', /^\/v1\/communities(\/[\w-]+\/groups(\/[\w-]+\/join)?)?$/],
  ['GET', /^\/v1\/gcalls\/grp-[\w-]+$/],
  ['POST', /^\/v1\/gcalls(\/adhoc|\/grp-[\w-]+\/(join|leave|signal|alive|add|decline))?$/],
  ['GET', /^\/v1\/groups\/[\w-]+\/links$/],
  ['POST', /^\/v1\/groups\/[\w-]+\/links$/],
  ['DELETE', /^\/v1\/groups\/[\w-]+\/links\/[\w-]+$/],
  ['PATCH', /^\/v1\/me$/],
  ['PUT', /^\/v1\/(mutes|me\/privacy|blocks\/[\w-]+)$/],
  ['DELETE', /^\/v1\/blocks\/[\w-]+$/],
  ['POST', /^\/v1\/(reports|groups|web\/person)$/],
  ['POST', /^\/v1\/groups\/[\w-]+\/members$/],
  ['DELETE', /^\/v1\/groups\/[\w-]+\/members\/[\w-]+$/],
  ['POST', /^\/v1\/calls(\/[\w-]+\/signal)?$/],
  ['POST', /^\/v1\/(messages|messages\/recall|typing|receipts|inbox\/ack|media|media\/big|self|auth\/logout)$/],
  ['POST', /^\/v1\/media\/big\/[\w-]+\/done$/],
  ['POST', /^\/v1\/users\/(batch|presence|[\w-]+\/presence)$/],
  ['POST', /^\/v1\/groups\/[\w-]+\/(messages|typing)$/],
  ['PUT', /^\/v1\/media\/big\/[\w-]+\/\d+$/],
  ['DELETE', /^\/v1\/(media\/big\/[\w-]+|web\/sync\/\d+)$/],
];
export const webMay = (m: string, p: string) => ALLOWED.some(([am, re]) => am === m && re.test(p));

const key = (raw: unknown) => {
  const s = String(raw ?? '');
  try {
    if (fromB64url(s).length === 32) return s;
  } catch {}
  throw new HttpError(400, 'BAD_KEY');
};
const live = (env: Env, id: string) => env.DB.prepare('SELECT * FROM web_links WHERE id = ? AND expires_at > ?').bind(id, now()).first<Link>();
/** Older messages on their way to one computer. */
const folder = (user: string, sid?: string) => `w/${user}/${sid ? `${sid}/` : ''}`;

/** Before anyone is logged in: the browser's side of linking. */
export async function webLinkRoute(c: Ctx, m: string, p: string): Promise<Response | null> {
  const env = c.env;
  if (m === 'POST' && p === '/v1/web/link') {
    const b = await readJson<{ pub: string; device?: string; spot?: string; tag?: string; countryCode?: string; number?: string }>(c.req);
    const pub = key(b.pub);
    const ip = clientIp(c.req) || 'x';
    await limit(env, 'weblink', ip, 200, 600);
    let forUser: string | null = null;
    const byNumber = b.number !== undefined;
    if (byNumber) {
      key(b.tag);
      const phone = normalisePhone(String(b.countryCode ?? ''), String(b.number));
      await limit(env, 'webnum', ip, 20, 3600, 'Too many tries. Please use the QR code, or try again later.');
      const u = await env.DB.prepare('SELECT id FROM users WHERE phone = ?').bind(phone).first<{ id: string }>();
      // The same answer when nobody has this number: this must not be a way to find out.
      if (u) {
        forUser = u.id;
        const n = await env.DB.prepare('SELECT COUNT(*) AS n FROM web_links WHERE for_user = ? AND expires_at > ?').bind(u.id, now()).first<{ n: number }>();
        if ((n?.n ?? 0) >= 5) throw new HttpError(429, 'SLOW_DOWN', 'Too many tries for this number. Please wait a few minutes.');
      }
    }
    const id = randomId(12);
    const secret = randomId(32);
    const until = now() + (byNumber ? CODE_MS : QR_MS);
    await env.DB.batch([
      env.DB.prepare('DELETE FROM web_links WHERE expires_at < ?').bind(now()),
      env.DB.prepare('INSERT INTO web_links (id, secret, pub, tag, for_user, device, created_at, expires_at, spot) VALUES (?,?,?,?,?,?,?,?,?)').bind(
        id,
        await sha256Hex(secret),
        pub,
        byNumber ? String(b.tag) : null,
        // Never matches anyone, and can't be approved by scanning either.
        byNumber ? (forUser ?? '-') : null,
        String(b.device ?? '').slice(0, 60),
        now(),
        until,
        spotOf(b.spot),
      ),
    ]);
    return json({ id, secret, until: until - now() });
  }

  // The browser asks until the phone has said yes. That answer comes once, with the login.
  if (m === 'POST' && p === '/v1/web/claim') {
    const b = await readJson<{ id: string; secret: string; wait?: boolean }>(c.req);
    // Waits here for a while rather than being asked every second.
    let l = await live(env, String(b.id ?? ''));
    const right = l && l.secret === (await sha256Hex(String(b.secret ?? '')));
    for (let i = 0; right && b.wait && l && !l.user_id && i < 20; i++) {
      await new Promise((r) => setTimeout(r, 1000));
      l = await live(env, String(b.id));
    }
    if (!l || l.secret !== (await sha256Hex(String(b.secret ?? '')))) throw new HttpError(404, 'LINK_GONE', 'This code is too old.');
    if (!l.user_id) return json({ ready: false });
    const took = await env.DB.prepare('DELETE FROM web_links WHERE id = ? RETURNING user_id, eph, box, spot').bind(l.id).first<{ user_id: string; eph: string; box: string; spot: Spot }>();
    if (!took) throw new HttpError(404, 'LINK_GONE');
    const token = randomId(32);
    const sid = randomId();
    const old = await env.DB.prepare("SELECT id FROM sessions WHERE user_id = ? AND kind = 'web' AND spot = ?").bind(took.user_id, took.spot).all<{ id: string }>();
    const phone = await env.DB.prepare("SELECT 1 FROM sessions WHERE user_id = ? AND kind = 'phone'").bind(took.user_id).first();
    if (!phone) throw new HttpError(404, 'LINK_GONE');
    await env.DB.batch([
      ...old.results.map((x) => env.DB.prepare('DELETE FROM sessions WHERE id = ?').bind(x.id)),
      env.DB.prepare("INSERT INTO sessions (id, user_id, token_hash, device, method, created_at, last_seen_at, kind, spot) VALUES (?,?,?,?,'web',?,?,'web',?)").bind(sid, took.user_id, await sha256Hex(token), l.device, now(), now(), took.spot),
    ]);
    for (const x of old.results) {
      await signOutSockets(env, took.user_id, { only: x.id });
      await wipeSync(env, took.user_id, x.id);
    }
    await hubPush(env, took.user_id, { type: 'web_linked', session: sid, device: l.device, spot: took.spot }, 'phone');
    return json({ ready: true, token, user: took.user_id, eph: took.eph, box: took.box });
  }
  return null;
}

/** Logged in, on the phone or in the browser. */
export async function webRoute(c: Ctx, me: Me, web: boolean, m: string, p: string, sid: string): Promise<Response | null> {
  const env = c.env;

  // Linking by number: the phone checks the code itself, against `tag`. We don't know the code.
  if (m === 'GET' && p === '/v1/web/links') {
    const r = await env.DB.prepare('SELECT id, pub, tag, device FROM web_links WHERE for_user = ? AND user_id IS NULL AND expires_at > ? ORDER BY created_at DESC LIMIT 5').bind(me.id, now()).all();
    return json({ links: r.results });
  }

  if (m === 'POST' && p === '/v1/web/approve') {
    const b = await readJson<{ id: string; eph: string; box: string }>(c.req);
    const box = String(b.box ?? '');
    if (!box || box.length > 20_000) throw new HttpError(400, 'BAD_BOX');
    await limit(env, 'webok', me.id, 30, 3600);
    const r = await env.DB.prepare('UPDATE web_links SET user_id = ?1, eph = ?2, box = ?3 WHERE id = ?4 AND user_id IS NULL AND expires_at > ?5 AND (for_user IS NULL OR for_user = ?1) RETURNING device')
      .bind(me.id, key(b.eph), box, String(b.id ?? ''), now())
      .first<{ device: string }>();
    if (!r) throw new HttpError(404, 'LINK_GONE', 'This code is too old. Try the new one on your computer.');
    return json({ ok: true, device: r.device });
  }

  // Who has this number. The phone finds people through its phone book; that list must not be touched from here.
  if (m === 'POST' && p === '/v1/web/person') {
    const b = await readJson<{ countryCode?: string; number?: string }>(c.req);
    await limit(env, 'person', me.id, 30, 3600);
    const u = await env.DB.prepare('SELECT id FROM users WHERE phone = ?').bind(normalisePhone(String(b.countryCode ?? ''), String(b.number ?? ''))).first<{ id: string }>();
    if (!u || u.id === me.id || (await blocked(env, me.id, u.id))) throw new HttpError(404, 'USER_NOT_FOUND', 'Nobody on BAATLY has this number.');
    return json({ id: u.id });
  }

  // Something for my own other device, sealed by me for me.
  if (m === 'POST' && p === '/v1/self') {
    const b = await readJson<{ body: string }>(c.req);
    const body = String(b.body ?? '');
    if (!body || body.length > 128 * 1024) throw new HttpError(400, 'BAD_MESSAGE');
    await limit(env, 'self', me.id, 600, 60);
    if (web) {
      await toOthers(env, me.id, sid, { type: 'self', body });
      return json({ ok: true });
    }
    if (!(await webOf(env, me.id))) return json({ ok: true, web: false });
    await toWeb(env, me.id, { type: 'self', body });
    return json({ ok: true, web: true });
  }

  // Older messages, encrypted by the phone, piece by piece.
  const s = p.match(/^\/v1\/web\/sync\/(\d{1,4})$/);
  if (s) {
    if (!env.MEDIA) throw new HttpError(503, 'MEDIA_NOT_CONFIGURED');
    // The phone says which computer it is for (older phones know only the newest one).
    const to = web ? sid : (await webOf(env, me.id, c.url.searchParams.get('to')))?.id;
    if (!to && m === 'PUT') return json({ web: false });
    if (!to) throw new HttpError(404, 'SYNC_GONE');
    const at = folder(me.id, to) + Number(s[1]);
    if (m === 'PUT' && !web) {
      const body = await c.req.arrayBuffer();
      if (!body.byteLength || body.byteLength > CHUNK_MAX) throw new HttpError(413, 'TOO_LARGE');
      await env.MEDIA.put(at, body);
      await toWeb(env, me.id, { type: 'sync', n: Number(s[1]), of: Number(c.url.searchParams.get('of')) || 1 }, to);
      return json({ ok: true, web: true });
    }
    if (m === 'GET' && web) {
      const o = await env.MEDIA.get(at);
      if (!o) throw new HttpError(404, 'SYNC_GONE');
      return new Response(o.body, { headers: { 'content-type': 'application/octet-stream', 'cache-control': 'no-store' } });
    }
    if (m === 'DELETE' && web) {
      await env.MEDIA.delete(at);
      return json({ ok: true });
    }
  }
  return null;
}

const webOf = (env: Env, user: string, sid?: string | null) =>
  env.DB.prepare("SELECT id FROM sessions WHERE user_id = ?1 AND kind = 'web' AND (?2 IS NULL OR id = ?2) ORDER BY created_at DESC").bind(user, sid ?? null).first<{ id: string }>();

/** From the phone: for all my computers, or `one` of them. */
async function toWeb(env: Env, user: string, event: Record<string, unknown>, one?: string) {
  const ev = { ...event, id: randomId(), at: now() };
  await env.DB.prepare("INSERT INTO web_inbox (id, sid, to_user, event, created_at) SELECT ?1, id, user_id, ?2, ?3 FROM sessions WHERE user_id = ?4 AND kind = 'web' AND (?5 IS NULL OR id = ?5)")
    .bind(ev.id, JSON.stringify(ev), ev.at, user, one ?? null).run();
  await hubPush(env, user, ev, 'web', one ? { to: one } : undefined);
}

/** From one computer: for the phone and the other computer. The trigger copies it for both; what I wrote myself I have. */
async function toOthers(env: Env, user: string, sid: string, event: Record<string, unknown>) {
  const ev = await deliver(env, user, event, 'phone');
  await Promise.all([env.DB.prepare('DELETE FROM web_inbox WHERE id = ? AND sid = ?').bind(ev.id, sid).run(), hubPush(env, user, ev, 'web', { but: sid })]);
}

export async function wipeSync(env: Env, user: string, sid?: string) {
  if (!env.MEDIA) return;
  try {
    const l = await env.MEDIA.list({ prefix: folder(user, sid), limit: 1000 });
    if (l.objects.length) await env.MEDIA.delete(l.objects.map((o) => o.key));
  } catch (err) {
    log.warn('sync files not removed', { err });
  }
}

/** The browser logged itself out, or was too quiet: the phone stops sending it things. */
export const webEnded = (env: Env, user: string, sid: string) => hubPush(env, user, { type: 'web_gone', session: sid }, 'phone');

/** Every hour: browsers nobody used for 30 days, or whose phone has been away for 14. And history nobody fetched. */
export async function expireWeb(env: Env) {
  const r = await env.DB.prepare(
    `DELETE FROM sessions WHERE kind = 'web' AND (last_seen_at < ?1 OR NOT EXISTS (SELECT 1 FROM sessions s WHERE s.user_id = sessions.user_id AND s.kind = 'phone' AND s.last_seen_at > ?2)) RETURNING id, user_id`,
  )
    .bind(now() - 30 * DAY, now() - 14 * DAY)
    .all<{ id: string; user_id: string }>();
  for (const x of r.results) {
    await signOutSockets(env, x.user_id, { only: x.id });
    await webEnded(env, x.user_id, x.id);
    await wipeSync(env, x.user_id, x.id);
  }
  await env.DB.prepare('DELETE FROM web_inbox WHERE created_at < ?').bind(now() - 30 * DAY).run();
  if (!env.MEDIA) return;
  const l = await env.MEDIA.list({ prefix: 'w/', limit: 1000 });
  const old = l.objects.filter((o) => o.uploaded.getTime() < now() - 7 * DAY).map((o) => o.key);
  if (old.length) await env.MEDIA.delete(old);
}

