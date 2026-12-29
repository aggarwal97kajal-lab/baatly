import { dayShown } from './day';
import { log } from './log';
import { deleteOwnMedia } from './media';
import { notify, phonesChanged, pushConfigured } from './fcm';
import { enqueue } from './jobs';
import { cleanPrivacy, faceFor, photoViewers, presenceFor, privacyOf, publicView, publicViews, shownName, waiting } from './privacy';
import { blocked, limit } from './safety';
import { Env, HttpError, fromB64url, json, now, randomId, readJson } from './util';

type Me = { id: string; phone: string; name: string; username: string | null; about: string };
type Ctx = { req: Request; env: Env; url: URL; later?: (p: Promise<unknown>) => void; gate?: Gate };
/** May this message go to `to`? The sender's hub remembers the answer, so sending doesn't wait for the database. */
export type Gate = (to: string, free?: boolean) => Promise<{ exists: boolean; blocked: boolean; title: string; ask: boolean }>;

const MAX_BODY = 64 * 1024;

function hub(env: Env, userId: string) {
  return env.HUB.get(env.HUB.idFromName(userId));
}

/** Pushes to live sockets; returns how many phones got it live. */
export const push = (env: Env, to: string, event: unknown) => hubPush(env, to, event);

/** `only`: just the phone, or just the computers. `which`: that login alone, or all but it. The number counts phones. */
export async function hubPush(env: Env, to: string, event: unknown, only?: 'phone' | 'web', which?: { to?: string; but?: string }): Promise<number> {
  try {
    const r = await hub(env, to).fetch(`https://hub/push?${new URLSearchParams({ ...(only ? { only } : {}), ...which })}`, { method: 'POST', body: JSON.stringify(event) });
    return ((await r.json()) as { live: number }).live ?? 0;
  } catch (e) {
    log.error('push failed', { err: e });
    return 0;
  }
}

/** Closes the open connections of a login that has ended. `keep`: all but this one. `only`: just this one. */
export async function signOutSockets(env: Env, userId: string, which: { keep?: string; only?: string }) {
  await hub(env, userId)
    .fetch('https://hub/signout', { method: 'POST', body: JSON.stringify(which) })
    .catch((err) => log.error('sockets not closed', { err }));
}

/** An id made by a phone. It becomes part of a file name on the other one, so nothing but these letters. */
export function messageId(raw: unknown): string {
  const id = String(raw ?? '');
  if (!/^[\w-]{1,64}$/.test(id)) throw new HttpError(400, 'BAD_MESSAGE');
  return id;
}

/** Under which name messages go out is asked again. */
export const gatesReset = (env: Env, userId: string) =>
  hub(env, userId).fetch('https://hub/gate-reset', { method: 'POST', body: JSON.stringify({ other: '*' }) }).then(() => {}, () => {});

/** Tell people who have this user saved that their photo/name/about changed. */
export async function profileChanged(env: Env, userId: string, also: string[] = []) {
  await gatesReset(env, userId);
  const r = await env.DB.prepare('SELECT user_id FROM user_contacts WHERE contact_id = ?1 UNION SELECT person_id FROM identity_people WHERE user_id = ?1 LIMIT 1000').bind(userId).all<{ user_id: string }>();
  const ids = [...new Set([...r.results.map((x) => x.user_id), ...also])];
  await enqueue(env, [{ t: 'live', users: ids, event: { type: 'profile', user: userId } }]);
}

/** The sender's hub keeps the message and sends it: the phone has its tick at once, as with the open connection. */
export async function queueSend(env: Env, me: Me, path: string, b: unknown) {
  const text = JSON.stringify(b);
  if (text.length > 1_900_000) throw new HttpError(413, 'MESSAGE_TOO_LARGE');
  const r = await hub(env, me.id).fetch('https://hub/queue', {
    method: 'POST',
    body: JSON.stringify({ path, body: b }),
    headers: { 'x-user': me.id, 'x-me': encodeURIComponent(JSON.stringify({ id: me.id, phone: me.phone, name: me.name, username: me.username, about: me.about })) },
  });
  if (!r.ok) throw new HttpError(503, 'TRY_AGAIN');
  return json({ ok: true, at: now() });
}

/** Store an event for `to` and push it live if they are connected. */
export async function deliver(env: Env, to: string, event: Record<string, unknown>, only?: 'phone', note?: Note) {
  const id = randomId();
  const ev = { ...event, id, at: now() };
  // Store (for offline phones) and push live at the same time. The phone
  // de-duplicates if it gets the same event both ways.
  const [, live] = await Promise.all([
    env.DB.prepare('INSERT INTO inbox (id, to_user, event, created_at) VALUES (?,?,?,?)').bind(id, to, JSON.stringify(ev), ev.at).run(),
    note ? tellHub(env, to, { ev, note }) : hubPush(env, to, ev, only),
  ]);
  return { ...ev, live };
}

/** What a notification says. */
export type Note = { title: string; body: string; data: Record<string, string> };

/** Gives a message to its receiver's hub, which wakes the phone if nobody is there. `live`: it was passed on already. */
export async function tellHub(env: Env, to: string, x: { ev: { id: string; at: number }; note?: Note; live?: number }): Promise<number> {
  try {
    const r = await hub(env, to).fetch('https://hub/msg', { method: 'POST', body: JSON.stringify({ to, ...x }) });
    return ((await r.json()) as { live: number }).live ?? 0;
  } catch (e) {
    log.error('push failed', { err: e });
    // The queue does it then.
    if (x.note) await enqueue(env, [{ t: 'notify', body: x.note.body, data: x.note.data, to: [{ user: to, title: x.note.title, ev: x.ev.id }] }], ACK_MS).catch(() => {});
    return 0;
  }
}

/** The same for many people: stored together in one go, then pushed live. */
export async function deliverMany(env: Env, items: { to: string; event: Record<string, unknown> }[]) {
  const at = now();
  const evs = items.map((x) => ({ to: x.to, ev: { ...x.event, id: randomId(), at } }));
  for (let i = 0; i < evs.length; i += 50) {
    await env.DB.batch(evs.slice(i, i + 50).map((x) => env.DB.prepare('INSERT INTO inbox (id, to_user, event, created_at) VALUES (?,?,?,?)').bind(x.ev.id, x.to, JSON.stringify(x.ev), at)));
  }
  return Promise.all(evs.map(async (x) => ({ to: x.to, id: x.ev.id, at, live: await push(env, x.to, x.ev) })));
}

export async function userExists(env: Env, id: string) {
  return !!(await env.DB.prepare('SELECT id FROM users WHERE id = ?').bind(id).first());
}

/**
 * A socket can look alive while the phone is gone. If the message went out live, the
 * notification waits a moment and is skipped when the phone has confirmed it by then. Not
 * long: two ticks have to be there within a second.
 */
export const ACK_MS = 600;

/** Accepts numbers as saved in a phone book and returns E.164, or null. */
function e164(raw: string): string | null {
  let s = String(raw ?? '').trim();
  const plus = s.startsWith('+');
  s = s.replace(/\D/g, '');
  if (!s) return null;
  if (plus) return s.length >= 8 && s.length <= 15 ? `+${s}` : null;
  if (s.startsWith('00')) return `+${s.slice(2)}`;
  if (s.length === 11 && s.startsWith('0')) s = s.slice(1);
  if (s.length === 10 && /^[6-9]/.test(s)) return `+91${s}`;
  if (s.length === 12 && s.startsWith('91')) return `+${s}`;
  return null;
}

export async function chatRoute(c: Ctx, me: Me, m: string, p: string, sessionId: string, web = false): Promise<Response | null> {
  const env = c.env;

  if (m === 'PUT' && p === '/v1/keys') {
    const b = await readJson<{ x25519: string }>(c.req);
    let raw: Uint8Array;
    try {
      raw = fromB64url(String(b.x25519 ?? ''));
    } catch {
      throw new HttpError(400, 'INVALID_KEY');
    }
    if (raw.length !== 32) throw new HttpError(400, 'INVALID_KEY');
    const old = await env.DB.prepare('SELECT x25519 FROM user_keys WHERE user_id = ?').bind(me.id).first<{ x25519: string }>();
    if (old?.x25519 === b.x25519) return json({ ok: true }); // sent on every app start: nothing to tell anyone
    await env.DB.prepare(
      'INSERT INTO user_keys (user_id, x25519, updated_at) VALUES (?,?,?) ON CONFLICT(user_id) DO UPDATE SET x25519 = excluded.x25519, updated_at = excluded.updated_at',
    )
      .bind(me.id, b.x25519, now())
      .run();
    // Contacts re-read the key, so their next message is readable here.
    const job = profileChanged(env, me.id).catch(() => {});
    if (c.later) c.later(job);
    return json({ ok: true });
  }

  if (m === 'POST' && p === '/v1/contacts/match') {
    // Stops someone from trying out the whole country's numbers.
    await limit(env, 'contacts', me.id, 120, 3600);
    const b = await readJson<{ numbers: string[] }>(c.req);
    const list = Array.isArray(b.numbers) ? b.numbers.slice(0, 5000) : [];
    const want = new Map<string, string>(); // e164 -> as sent
    for (const n of list) {
      const e = e164(n);
      if (e && e !== me.phone) want.set(e, n);
    }
    const phones = [...want.keys()];
    const out: unknown[] = [];
    for (let i = 0; i < phones.length; i += 90) {
      const chunk = phones.slice(i, i + 90);
      const q = `SELECT u.id, u.phone, u.name, u.username, u.about, u.photo_ver, u.cover_ver, k.x25519 FROM users u LEFT JOIN user_keys k ON k.user_id = u.id WHERE u.phone IN (${chunk.map(() => '?').join(',')})`;
      const r = await env.DB.prepare(q).bind(...chunk).all<{ id: string; about: string; photo_ver: number }>();
      // They were found by their number, so whoever asks has it.
      const views = await publicViews(env, r.results, me.id);
      out.push(...views.map((v, n) => ({ ...v, phone: (r.results[n] as { phone?: string }).phone })));
    }
    // The uploaded phone book is not stored. We only remember which BAATLY
    // users are in it, so "My contacts" privacy options can be enforced.
    const ids = (out as { id: string }[]).map((u) => u.id);
    const stmts = [env.DB.prepare('DELETE FROM user_contacts WHERE user_id = ?').bind(me.id)];
    for (const id of ids) stmts.push(env.DB.prepare('INSERT OR IGNORE INTO user_contacts (user_id, contact_id) VALUES (?,?)').bind(me.id, id));
    for (let i = 0; i < stmts.length; i += 50) await env.DB.batch(stmts.slice(i, i + 50));
    return json({ users: out });
  }

  // Everyone in the chat list at once, instead of one request per chat.
  if (m === 'POST' && p === '/v1/users/batch') {
    const b = await readJson<{ ids: string[] }>(c.req);
    const ids = [...new Set((Array.isArray(b.ids) ? b.ids : []).map(String))].slice(0, 90);
    if (!ids.length) return json({ users: [] });
    const r = await env.DB.prepare(
      `SELECT u.id, u.phone, u.name, u.username, u.about, u.photo_ver, u.cover_ver, k.x25519 FROM users u LEFT JOIN user_keys k ON k.user_id = u.id WHERE u.id IN (${ids.map(() => '?').join(',')})`,
    )
      .bind(...ids)
      .all<{ id: string; about: string; photo_ver: number }>();
    const asks = await env.DB.prepare('SELECT from_id FROM dm_requests WHERE user_id = ? AND ok = 0 AND from_id IN (SELECT value FROM json_each(?))').bind(me.id, JSON.stringify(ids)).all<{ from_id: string }>();
    const ask = new Set(asks.results.map((x) => x.from_id));
    return json({ users: (await publicViews(env, r.results, me.id)).map((u) => (ask.has(u.id) ? { ...u, request: true } : u)) });
  }

  // Someone by their exact username. Only exact, and not often: nobody can collect a list of people.
  if (m === 'GET' && p === '/v1/users/find') {
    await limit(env, 'find', me.id, 60, 3600);
    const u = (c.url.searchParams.get('u') ?? '').trim().toLowerCase().replace(/^@/, '');
    if (!/^[a-z0-9._]{3,20}$/.test(u)) throw new HttpError(400, 'INVALID_USERNAME');
    const row = await env.DB.prepare(
      'SELECT u.id, u.phone, u.name, u.username, u.about, u.photo_ver, u.cover_ver, k.x25519 FROM users u LEFT JOIN user_keys k ON k.user_id = u.id WHERE u.username = ?',
    )
      .bind(u)
      .first<{ id: string; username: string; about: string; photo_ver: number }>();
    // The same answer whether there is no such person, they don't want to be found, or one blocked the other.
    if (!row || row.id === me.id || (await blocked(env, me.id, row.id)) || !(await privacyOf(env, row.id)).find) throw new HttpError(404, 'USER_NOT_FOUND', 'Nobody has this username.');
    // Someone who saved me needs no request, but from now on I see their username, not their number.
    await env.DB.prepare(
      `INSERT INTO dm_requests (user_id, from_id, ok, found, created_at) SELECT ?1, ?2, EXISTS (SELECT 1 FROM user_contacts WHERE user_id = ?1 AND contact_id = ?2), 1, ?3 WHERE true
       ON CONFLICT(user_id, from_id) DO UPDATE SET found = 1`,
    )
      .bind(row.id, me.id, now())
      .run();
    // They were found by it, so it can be shown, whichever identity they use.
    return json({ user: { ...(await publicView(env, row, me.id)), username: row.username } });
  }

  // "Accept" on a message request. Also when I write to them first.
  const ac = p.match(/^\/v1\/users\/([\w-]+)\/accept$/);
  if (m === 'POST' && ac) {
    await env.DB.prepare('INSERT INTO dm_requests (user_id, from_id, ok, created_at) SELECT ?1, id, 1, ?3 FROM users WHERE id = ?2 ON CONFLICT(user_id, from_id) DO UPDATE SET ok = 1').bind(me.id, ac[1], now()).run();
    await hub(env, ac[1]).fetch('https://hub/gate-reset', { method: 'POST', body: JSON.stringify({ other: me.id }) }).catch(() => {});
    return json({ ok: true });
  }

  const um = p.match(/^\/v1\/users\/([\w-]+)$/);
  if (m === 'GET' && um) {
    const row = await env.DB.prepare(
      'SELECT u.id, u.phone, u.name, u.username, u.about, u.photo_ver, u.cover_ver, k.x25519 FROM users u LEFT JOIN user_keys k ON k.user_id = u.id WHERE u.id = ?',
    )
      .bind(um[1])
      .first<{ id: string; about: string; photo_ver: number }>();
    if (!row) throw new HttpError(404, 'USER_NOT_FOUND');
    const [view, ask] = await Promise.all([publicView(env, row, me.id), waiting(env, me.id, row.id)]);
    return json({ user: ask ? { ...view, request: true } : view });
  }

  const ph = p.match(/^\/v1\/users\/([\w-]+)\/photo$/);
  if (m === 'GET' && ph) {
    const row = await env.DB.prepare('SELECT id, photo, photo_ver, about FROM users WHERE id = ?').bind(ph[1]).first<{ id: string; photo: string | null; photo_ver: number; about: string }>();
    if (!row) throw new HttpError(404, 'NO_PHOTO');
    const v = await publicView(env, row, me.id);
    if (!v.photo_ver) throw new HttpError(404, 'NO_PHOTO');
    if (row.id === me.id) {
      // My own phone keeps my usual photo.
      const d = await env.DB.prepare('SELECT usual FROM day_profiles WHERE user_id = ? AND shown >= 0').bind(me.id).first<{ usual: string | null }>();
      if (d && !d.usual) throw new HttpError(404, 'NO_PHOTO');
      if (d) return json({ photo: d.usual, ver: row.photo_ver });
    }
    const face = await faceFor(env, row.id, me.id);
    if (face) {
      const f = await env.DB.prepare('SELECT photo FROM identities WHERE user_id = ? AND kind = ?').bind(row.id, face.kind).first<{ photo: string | null }>();
      if (!f?.photo) throw new HttpError(404, 'NO_PHOTO');
      return json({ photo: f.photo, ver: face.photo_ver });
    }
    if (!row.photo) throw new HttpError(404, 'NO_PHOTO');
    return json({ photo: row.photo, ver: row.photo_ver });
  }

  // A new photo, thumbnail first: straight to everyone who may see it and is online,
  // while the full one is still on its way up. Nothing is stored.
  if (m === 'POST' && p === '/v1/me/photo/live') {
    await limit(env, 'photo', me.id, 60, 3600);
    const mini = String((await readJson<{ mini: string }>(c.req)).mini ?? '');
    if (!/^[A-Za-z0-9+/=]{40,16000}$/.test(mini)) throw new HttpError(400, 'BAD_PHOTO');
    if (await dayShown(env, me.id)) return json({ ok: true });
    const users = await photoViewers(env, me.id);
    const event = { type: 'photo', user: me.id, mini };
    await Promise.all(users.slice(0, 30).map((u) => push(env, u, event)));
    if (users.length > 30) await enqueue(env, [{ t: 'live', users: users.slice(30), event }]);
    return json({ ok: true });
  }

  const cv = p.match(/^\/v1\/users\/([\w-]+)\/cover$/);
  if (m === 'GET' && cv) {
    const row = await env.DB.prepare('SELECT id, cover_ver FROM users WHERE id = ?').bind(cv[1]).first<{ id: string; cover_ver: number }>();
    const ver = row && (await publicView(env, row, me.id)).cover_ver;
    if (!ver) throw new HttpError(404, 'NO_COVER');
    const face = await faceFor(env, cv[1], me.id);
    const got = await (face
      ? env.DB.prepare('SELECT photo FROM identity_covers WHERE user_id = ? AND kind = ?').bind(cv[1], face.kind)
      : env.DB.prepare('SELECT photo FROM covers WHERE user_id = ?').bind(cv[1])
    ).first<{ photo: string }>();
    if (!got) throw new HttpError(404, 'NO_COVER');
    return json({ photo: got.photo, ver });
  }

  if (m === 'PUT' && p === '/v1/me/cover') {
    await limit(env, 'photo', me.id, 30, 3600);
    const photo = String((await readJson<{ photo: string }>(c.req)).photo ?? '');
    if (photo.length < 100 || photo.length > 1_200_000) throw new HttpError(413, 'PHOTO_TOO_LARGE', 'This photo is too large.');
    const ver = now();
    await env.DB.batch([
      env.DB.prepare('INSERT OR REPLACE INTO covers (user_id, photo, ver) VALUES (?,?,?)').bind(me.id, photo, ver),
      env.DB.prepare('UPDATE users SET cover_ver = ? WHERE id = ?').bind(ver, me.id),
    ]);
    await profileChanged(env, me.id);
    return json({ ver });
  }

  if (m === 'DELETE' && p === '/v1/me/cover') {
    await env.DB.batch([
      env.DB.prepare('DELETE FROM covers WHERE user_id = ?').bind(me.id),
      env.DB.prepare('UPDATE users SET cover_ver = 0 WHERE id = ?').bind(me.id),
    ]);
    await profileChanged(env, me.id);
    return json({ ok: true });
  }

  if (m === 'PUT' && p === '/v1/me/photo') {
    await limit(env, 'photo', me.id, 30, 3600);
    const b = await readJson<{ photo: string }>(c.req);
    const photo = String(b.photo ?? '');
    if (photo.length < 100 || photo.length > 1_200_000) throw new HttpError(413, 'PHOTO_TOO_LARGE', 'This photo is too large.');
    // Dynamic profile shows another one now: this one waits for its turn.
    const held = await env.DB.prepare('UPDATE day_profiles SET usual = ? WHERE user_id = ? AND shown >= 0').bind(photo, me.id).run();
    if (held.meta.changes) return json({ ver: 0, later: true });
    await env.DB.prepare('UPDATE users SET photo = ?, photo_ver = MAX(photo_ver + 1, ?) WHERE id = ?').bind(photo, Math.floor(now() / 1000), me.id).run();
    const r = await env.DB.prepare('SELECT photo_ver FROM users WHERE id = ?').bind(me.id).first<{ photo_ver: number }>();
    await profileChanged(env, me.id);
    return json({ ver: r?.photo_ver ?? 1 });
  }

  if (m === 'DELETE' && p === '/v1/me/photo') {
    const held = await env.DB.prepare('UPDATE day_profiles SET usual = NULL WHERE user_id = ? AND shown >= 0').bind(me.id).run();
    if (held.meta.changes) return json({ ok: true });
    await env.DB.prepare('UPDATE users SET photo = NULL, photo_ver = 0 WHERE id = ?').bind(me.id).run();
    await profileChanged(env, me.id);
    return json({ ok: true });
  }

  if (m === 'PUT' && p === '/v1/mutes') {
    const b = await readJson<{ peer: string; until: number | null }>(c.req);
    const peer = String(b.peer ?? '');
    if (!peer) throw new HttpError(400, 'BAD_PEER');
    if (b.until && Number(b.until) > now()) {
      await env.DB.prepare('INSERT OR REPLACE INTO mutes (user_id, peer_id, until) VALUES (?,?,?)').bind(me.id, peer, Number(b.until)).run();
    } else {
      await env.DB.prepare('DELETE FROM mutes WHERE user_id = ? AND peer_id = ?').bind(me.id, peer).run();
    }
    await phonesChanged(env, me.id);
    return json({ ok: true });
  }

  if (m === 'GET' && p === '/v1/me/privacy') {
    const r = await env.DB.prepare('SELECT privacy FROM users WHERE id = ?').bind(me.id).first<{ privacy: string }>();
    let v: unknown = {};
    try {
      v = JSON.parse(r?.privacy || '{}');
    } catch {}
    return json({ privacy: cleanPrivacy(v) });
  }

  if (m === 'PUT' && p === '/v1/me/privacy') {
    const b = await readJson<{ privacy: unknown }>(c.req);
    // Older apps don't know about "find" and mustn't turn it back on.
    const v = cleanPrivacy(b.privacy);
    if ((b.privacy as { find?: unknown } | null)?.find === undefined) v.find = (await privacyOf(env, me.id)).find;
    await env.DB.prepare('UPDATE users SET privacy = ? WHERE id = ?').bind(JSON.stringify(v), me.id).run();
    return json({ privacy: v });
  }

  // Chat list: who is online right now, and subscribe to live changes for them.
  if (m === 'POST' && p === '/v1/users/presence') {
    const b = await readJson<{ ids: string[] }>(c.req);
    const ids = [...new Set((Array.isArray(b.ids) ? b.ids : []).map(String))].filter((x) => /^[\w-]{1,64}$/.test(x) && x !== me.id).slice(0, 60);
    const out: Record<string, unknown> = {};
    await Promise.all(
      ids.map(async (id) => {
        try {
          if (await blocked(env, me.id, id)) return;
          const h = hub(env, id);
          await h.fetch('https://hub/watch', { method: 'POST', body: JSON.stringify({ watcher: me.id }) });
          const r = (await (await h.fetch('https://hub/presence')).json()) as { online: boolean; lastSeen: number | null };
          out[id] = await presenceFor(env, id, me.id, r.online, r.lastSeen);
        } catch {}
      }),
    );
    return json({ users: out });
  }

  const pm = p.match(/^\/v1\/users\/([\w-]+)\/presence$/);
  if ((m === 'GET' || m === 'POST') && pm) {
    if (await blocked(env, me.id, pm[1])) return json({ online: false, lastSeen: null });
    const h = hub(env, pm[1]);
    // POST = "I have this chat open": get pushed online/offline changes instantly.
    if (m === 'POST') await h.fetch('https://hub/watch', { method: 'POST', body: JSON.stringify({ watcher: me.id }) });
    const r = (await (await h.fetch('https://hub/presence')).json()) as { online: boolean; lastSeen: number | null };
    return json(await presenceFor(env, pm[1], me.id, r.online, r.lastSeen));
  }

  if (m === 'POST' && p === '/v1/messages') {
    const b = await readJson<{ to: string; msgId: string; body: string; silent?: boolean }>(c.req);
    const to = String(b.to ?? '');
    const body = String(b.body ?? '');
    const msgId = messageId(b.msgId);
    if (!body) throw new HttpError(400, 'BAD_MESSAGE');
    if (body.length > MAX_BODY) throw new HttpError(413, 'MESSAGE_TOO_LARGE');
    if (!c.gate && c.url.searchParams.get('q') === '1') return queueSend(env, me, p, { to, msgId, body });
    // These checks run together to keep sending fast.
    let exists = false;
    let isBlocked = false;
    let title: string;
    let ask: boolean;
    if (to !== me.id && c.gate) ({ exists, blocked: isBlocked, title, ask } = await c.gate(to));
    else {
      [exists, isBlocked, title, ask] = await Promise.all([to === me.id ? false : userExists(env, to), blocked(env, me.id, to), shownName(env, me, to), waiting(env, to, me.id), limit(env, 'msg', me.id, 120, 60)]);
    }
    if (!exists) throw new HttpError(404, 'USER_NOT_FOUND');
    // Blocked: pretend it was sent (like WhatsApp: one tick, never delivered).
    if (isBlocked) return json({ ok: true, at: now() });
    // FCM data is limited to 4 KB; big ones (photos with previews) just say "New message".
    const note = b.silent || !pushConfigured(env) ? undefined : { title, body: ask ? 'Message request' : 'New message', data: { type: 'msg', chat: me.id, from: me.id, msgId, body: body.length < 3000 ? body : '', ...(ask ? { req: '1' } : {}) } as Record<string, string> };
    const ev = await deliver(env, to, { type: 'msg', from: me.id, msgId, body, ...(b.silent ? { silent: true } : {}) }, undefined, note);
    return json({ ok: true, at: ev.at });
  }

  // Delete for everyone: whatever the server still holds of my message goes now.
  // The phones are told separately, by an encrypted "delete" message.
  if (m === 'POST' && p === '/v1/messages/recall') {
    await limit(env, 'recall', me.id, 300, 3600);
    const b = await readJson<{ msgId: string; to?: string[]; group?: string; media?: string[]; capsule?: string }>(c.req);
    const msgId = String(b.msgId ?? '');
    if (!msgId) throw new HttpError(400, 'BAD_MESSAGE');
    let to = (Array.isArray(b.to) ? b.to : []).map(String).slice(0, 90);
    if (b.group) {
      const g = await env.DB.prepare('SELECT user_id FROM group_members WHERE group_id = ? AND EXISTS (SELECT 1 FROM group_members WHERE group_id = ? AND user_id = ?)')
        .bind(String(b.group), String(b.group), me.id)
        .all<{ user_id: string }>();
      to = g.results.map((x) => x.user_id);
    }
    // Still waiting for a phone that is off: drop it before it arrives.
    let waiting = 0;
    for (let i = 0; i < to.length; i += 80) {
      const part = to.slice(i, i + 80);
      const r = await env.DB.prepare(
        `DELETE FROM inbox WHERE to_user IN (${part.map(() => '?').join(',')}) AND json_extract(event, '$.msgId') = ? AND json_extract(event, '$.from') = ?`,
      )
        .bind(...part, msgId, me.id)
        .run();
      await env.DB.prepare(`DELETE FROM web_inbox WHERE to_user IN (${part.map(() => '?').join(',')}) AND json_extract(event, '$.msgId') = ? AND json_extract(event, '$.from') = ?`)
        .bind(...part, msgId, me.id)
        .run();
      waiting += r.meta.changes ?? 0;
    }
    // Their notification has it already: BAATLY takes it out of there, also while it is closed.
    if (pushConfigured(env)) {
      const data = { type: 'gone', chat: b.group ? String(b.group) : me.id, from: me.id, msgId, ...(b.group ? { group: String(b.group) } : {}) };
      const others = to.filter((u) => u !== me.id);
      const job = (async () => {
        // Too many for one go: the queue, piece by piece.
        if (others.length > 20) return enqueue(env, [{ t: 'notify', body: '', data, to: others.map((user) => ({ user, title: '' })) }]);
        await Promise.all(
          others.map(async (u) => {
            if (!b.group && (await blocked(env, me.id, u))) return;
            await tellHub(env, u, { ev: { id: '', at: now() }, live: 0, note: { title: '', body: '', data } });
          }),
        );
      })().catch((err) => log.warn('deletion not told', { err }));
      if (c.later) c.later(job);
      else await job;
    }
    const files = await deleteOwnMedia(env, me.id, (Array.isArray(b.media) ? b.media : []).map(String).slice(0, 50));
    if (b.capsule) await env.DB.prepare('DELETE FROM capsules WHERE id = ? AND owner_id = ?').bind(String(b.capsule), me.id).run();
    return json({ ok: true, waiting, files });
  }

  // Screen share in a chat: the two phones find each other through here. Nothing is stored.
  if (m === 'POST' && p === '/v1/share/signal') {
    const b = await readJson<{ to: string; id: string; action: string; data?: string }>(c.req);
    const to = String(b.to ?? '');
    const action = String(b.action ?? '');
    const data = b.data == null ? null : String(b.data);
    if (!['want', 'offer', 'answer', 'ice', 'leave', 'end'].includes(action) || !b.id || (data?.length ?? 0) > 60_000) throw new HttpError(400, 'BAD_ACTION');
    if (to === me.id || (await blocked(env, me.id, to))) return json({ live: 0 });
    if (action === 'want') await limit(env, 'share', me.id, 60, 600);
    const live = await push(env, to, { type: 'share', action, id: String(b.id).slice(0, 64), from: me.id, data });
    return json({ live });
  }

  if (m === 'POST' && p === '/v1/receipts') {
    const b = await readJson<{ to: string; msgIds: string[]; status: string; group?: string }>(c.req);
    const status = b.status === 'read' ? 'read' : 'delivered';
    const ids = (Array.isArray(b.msgIds) ? b.msgIds : []).map(String).slice(0, 500);
    const to = String(b.to ?? '');
    if (!ids.length || !(c.gate ? (await c.gate(to, true)).exists : await userExists(env, to))) return json({ ok: true });
    await deliver(env, b.to, { type: 'receipt', from: me.id, msgIds: ids, status, at: Date.now(), ...(b.group ? { group: String(b.group) } : {}) });
    return json({ ok: true });
  }

  // The ticks of what I wrote in one chat, while they wait for my app to open (the chat bubble asks). Nothing is taken out.
  if (m === 'GET' && p === '/v1/receipts') {
    const [from, group] = [c.url.searchParams.get('from') ?? '', c.url.searchParams.get('group') ?? ''];
    const r = await env.DB.prepare(
      `SELECT event FROM inbox WHERE to_user = ?1 AND json_extract(event, '$.type') = 'receipt' AND COALESCE(json_extract(event, '$.group'), '') = ?2 AND (?2 != '' OR json_extract(event, '$.from') = ?3) ORDER BY created_at DESC LIMIT 200`,
    )
      .bind(me.id, group, from)
      .all<{ event: string }>();
    return json({ receipts: r.results.map((x) => JSON.parse(x.event)).map((e) => ({ from: e.from, msgIds: e.msgIds, status: e.status })) });
  }

  if (m === 'POST' && p === '/v1/typing') {
    const b = await readJson<{ to: string; typing: boolean }>(c.req);
    if (await blocked(env, me.id, String(b.to ?? ''))) return json({ ok: true });
    await push(env, String(b.to ?? ''), { type: 'typing', from: me.id, typing: !!b.typing });
    return json({ ok: true });
  }

  if (m === 'GET' && p === '/v1/inbox') {
    // Page by page: `next` is where the following page starts, missing on the last one.
    const size = Math.min(500, Math.max(1, Number(c.url.searchParams.get('limit')) || 500));
    const [at, id] = (c.url.searchParams.get('after') ?? '').split('~');
    const r = await (web
      ? env.DB.prepare('SELECT id, event, created_at FROM web_inbox WHERE sid = ? AND (created_at, id) > (?, ?) ORDER BY created_at, id LIMIT ?')
      : env.DB.prepare('SELECT id, event, created_at FROM inbox WHERE to_user = ? AND (created_at, id) > (?, ?) ORDER BY created_at, id LIMIT ?')
    ).bind(web ? sessionId : me.id, Number(at) || 0, id ?? '', size + 1)
      .all<{ id: string; event: string; created_at: number }>();
    const page = r.results.slice(0, size);
    const last = page[page.length - 1];
    return json({ events: page.map((x) => JSON.parse(x.event)), ...(r.results.length > size ? { next: `${last.created_at}~${last.id}` } : {}) });
  }

  // One waiting message, for a notification: big ones don't fit in the push itself.
  const im = p.match(/^\/v1\/inbox\/([\w-]+)$/);
  if (m === 'GET' && im) {
    const r = await env.DB.prepare("SELECT event FROM inbox WHERE to_user = ? AND json_extract(event, '$.msgId') = ? LIMIT 1").bind(me.id, im[1]).first<{ event: string }>();
    if (!r) throw new HttpError(404, 'NOT_WAITING');
    return json({ event: JSON.parse(r.event) });
  }

  if (m === 'POST' && p === '/v1/inbox/ack') {
    const b = await readJson<{ ids: string[] }>(c.req);
    const ids = (Array.isArray(b.ids) ? b.ids : []).map(String).slice(0, 500);
    if (web) {
      await env.DB.prepare('DELETE FROM web_inbox WHERE sid = ? AND id IN (SELECT value FROM json_each(?))').bind(sessionId, JSON.stringify(ids)).run();
      return json({ ok: true });
    }
    for (let i = 0; i < ids.length; i += 90) {
      const chunk = ids.slice(i, i + 90);
      await env.DB.prepare(`DELETE FROM inbox WHERE to_user = ? AND id IN (${chunk.map(() => '?').join(',')})`)
        .bind(me.id, ...chunk)
        .run();
    }
    return json({ ok: true });
  }

  // "Send a test notification" (Settings › Notifications): checks this phone gets pushes for this account.
  if (m === 'POST' && p === '/v1/push/test') {
    await limit(env, 'pushtest', me.id, 10, 3600);
    if (!pushConfigured(env)) return json({ ok: false, configured: false });
    const n = await env.DB.prepare('SELECT COUNT(*) AS n FROM push_tokens WHERE user_id = ?').bind(me.id).first<{ n: number }>();
    await notify(env, me.id, 'BAATLY', 'Test notification · notifications are working', { type: 'msg', chat: 'test', from: '', msgId: `test-${Date.now()}`, body: '' });
    return json({ ok: true, configured: true, phones: n?.n ?? 0 });
  }

  if (m === 'PUT' && p === '/v1/push/token') {
    const b = await readJson<{ token: string }>(c.req);
    const token = String(b.token ?? '');
    if (token.length < 20 || token.length > 4096) throw new HttpError(400, 'BAD_TOKEN');
    await env.DB.prepare(
      'INSERT INTO push_tokens (token, user_id, session_id, updated_at) VALUES (?,?,?,?) ON CONFLICT(token, user_id) DO UPDATE SET session_id = excluded.session_id, updated_at = excluded.updated_at',
    )
      .bind(token, me.id, sessionId, now())
      .run();
    await phonesChanged(env, me.id);
    return json({ ok: true, configured: pushConfigured(env) });
  }

  if (m === 'GET' && p === '/v1/ws') {
    if (c.req.headers.get('upgrade')?.toLowerCase() !== 'websocket') throw new HttpError(426, 'UPGRADE_REQUIRED');
    const req = new Request(c.req);
    req.headers.set('x-user', me.id);
    req.headers.set('x-session', sessionId);
    if (web) req.headers.set('x-web', '1');
    else req.headers.delete('x-web');
    // The hub sends messages for this user straight from the socket.
    req.headers.set('x-me', encodeURIComponent(JSON.stringify({ id: me.id, phone: me.phone, name: me.name, username: me.username, about: me.about })));
    return hub(env, me.id).fetch(req);
  }

  // Scheduled messages and message reminders live in the user's hub (alarm fires them).
  const sch = p.match(/^\/v1\/(scheduled|reminders)(?:\/([\w-]{1,80}))?$/);
  if (sch) {
    const body = m === 'POST' ? await c.req.text() : undefined;
    if (body && body.length > 400_000) throw new HttpError(413, 'TOO_BIG');
    // "Send when online": waits here until they open BAATLY.
    let wait: { when?: string; to?: string } = {};
    try {
      wait = body && sch[1] === 'scheduled' ? JSON.parse(body) : {};
    } catch {}
    const to = wait.when === 'online' ? String(wait.to ?? '') : '';
    if (wait.when === 'online') {
      if (to === me.id || !(await userExists(env, to))) throw new HttpError(404, 'USER_NOT_FOUND');
      if ((await presenceFor(env, to, me.id, false, null)).hidden) throw new HttpError(403, 'HIDDEN', "They hide when they're online, so this isn't available.");
    }
    const req = new Request(`https://hub/${sch[1]}${sch[2] ? `/${sch[2]}` : ''}`, { method: m, body });
    req.headers.set('x-user', me.id);
    req.headers.set('x-me', encodeURIComponent(JSON.stringify({ id: me.id, phone: me.phone, name: me.name, username: me.username, about: me.about })));
    const r = await hub(env, me.id).fetch(req);
    if (to && r.ok) {
      const { online } = (await (await hub(env, to).fetch('https://hub/awaited', { method: 'POST', body: JSON.stringify({ who: me.id }) })).json()) as { online: boolean };
      if (online) await hub(env, me.id).fetch('https://hub/came-online', { method: 'POST', body: JSON.stringify({ user: to }) });
    }
    return r;
  }

  return null;
}
