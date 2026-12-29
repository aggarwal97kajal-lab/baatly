import { facesFor, numbersFor, shownName } from './privacy';
import { push } from './chat';
import { pushConfigured } from './fcm';
import { enqueue } from './jobs';
import { dropMedia } from './media';
import { blocked, limit } from './safety';
import { Env, HttpError, json, now, randomId, readJson } from './util';

type Me = { id: string; name: string; username?: string | null };
type Ctx = { req: Request; env: Env; url: URL };

const TTL = 24 * 60 * 60 * 1000;
const MAX_BODY = 3 * 1024 * 1024; // base64 chars (~2.2 MB photo)
const MAX_VIEWERS = 5000;

export async function statusRoute(c: Ctx, me: Me, m: string, p: string): Promise<Response | null> {
  const env = c.env;
  const t = now();

  if (m === 'POST' && p === '/v1/status') {
    const b = await readJson<{ body: string; keys: Record<string, string>; allowShare?: boolean; mentions?: string[]; reshareOf?: string; media?: string }>(c.req);
    const body = String(b.body ?? '');
    if (!body) throw new HttpError(400, 'BAD_STATUS');
    if (body.length > MAX_BODY) throw new HttpError(413, 'STATUS_TOO_LARGE', 'This photo is too large. Try a smaller one.');
    await limit(env, 'story', me.id, 100, 86400, 'You can post up to 100 stories a day. Please try again tomorrow.');
    const all = Object.entries(b.keys ?? {}).filter(([v, k]) => typeof v === 'string' && typeof k === 'string' && k.length < 2000);
    const keys: [string, string][] = [];
    for (const kv of all) if (kv[0] === me.id || !(await blocked(env, me.id, kv[0]))) keys.push(kv);
    if (!keys.some(([v]) => v === me.id)) throw new HttpError(400, 'OWNER_KEY_MISSING');
    if (keys.length > MAX_VIEWERS + 1) throw new HttpError(400, 'TOO_MANY_VIEWERS');
    // The film of a video status, which this person uploaded just before.
    const film = b.media ? String(b.media) : null;
    if (film && !(await env.DB.prepare('SELECT 1 FROM media WHERE id = ? AND owner_id = ?').bind(film, me.id).first())) throw new HttpError(400, 'BAD_MEDIA', "The video didn't arrive. Please try again.");
    // Someone else's story in mine: only when they mentioned me and allow sharing.
    const from = b.reshareOf ? String(b.reshareOf) : '';
    let source: { owner_id: string } | null = null;
    if (from) {
      source = await env.DB.prepare(
        'SELECT s.owner_id FROM statuses s JOIN status_keys k ON k.status_id = s.id AND k.viewer_id = ? WHERE s.id = ? AND s.expires_at > ? AND s.allow_share = 1 AND k.mentioned = 1',
      )
        .bind(me.id, from, t)
        .first<{ owner_id: string }>();
      if (!source || (await blocked(env, me.id, source.owner_id))) throw new HttpError(403, 'NO_RESHARE', "This story can't be reshared.");
    }
    const mentioned = new Set((Array.isArray(b.mentions) ? b.mentions : []).map(String));
    const id = randomId();
    const stmts = [
      env.DB.prepare('INSERT INTO statuses (id, owner_id, body, allow_share, created_at, expires_at, media) VALUES (?,?,?,?,?,?,?)').bind(
        id,
        me.id,
        body,
        b.allowShare === false ? 0 : 1,
        t,
        t + TTL,
        film,
      ),
    ];
    for (const [viewer, sealed] of keys) {
      stmts.push(env.DB.prepare('INSERT OR REPLACE INTO status_keys (status_id, viewer_id, sealed, mentioned) VALUES (?,?,?,?)').bind(id, viewer, sealed, mentioned.has(viewer) ? 1 : 0));
    }
    for (let i = 0; i < stmts.length; i += 50) await env.DB.batch(stmts.slice(i, i + 50));
    // Tell viewers who are online right now, so it shows up immediately.
    const viewers = keys.map(([v]) => v).filter((v) => v !== me.id);
    for (let i = 0; i < viewers.length; i += 20) {
      await Promise.all(viewers.slice(i, i + 20).map((v) => push(env, v, { type: 'status', from: me.id, id })));
    }
    // My own other devices show it as well.
    await push(env, me.id, { type: 'status', from: me.id, id });
    if (source) {
      const old = await env.DB.prepare('SELECT reshared FROM status_views WHERE status_id = ? AND viewer_id = ?').bind(from, me.id).first<{ reshared: number }>();
      await env.DB.prepare('INSERT INTO status_views (status_id, viewer_id, at, reshared) VALUES (?,?,?,1) ON CONFLICT(status_id, viewer_id) DO UPDATE SET reshared = 1').bind(from, me.id, t).run();
      await tellOwner(env, me, from, source.owner_id, old?.reshared ? '' : 'Reshared your story');
    }
    return json({ id, createdAt: t, expiresAt: t + TTL });
  }

  // Statuses other people shared with me (newest last).
  if (m === 'GET' && p === '/v1/status/feed') {
    const r = await env.DB.prepare(
      `SELECT s.id, s.owner_id, s.allow_share, s.created_at, k.sealed, u.name, u.phone, u.username, uk.x25519,
              k.mentioned, v.at IS NOT NULL AS viewed, COALESCE(v.liked, 0) = 1 AS liked
         FROM status_keys k
         JOIN statuses s ON s.id = k.status_id
         JOIN users u ON u.id = s.owner_id
         LEFT JOIN user_keys uk ON uk.user_id = s.owner_id
         LEFT JOIN status_views v ON v.status_id = s.id AND v.viewer_id = ?
        WHERE k.viewer_id = ? AND s.owner_id != ? AND s.expires_at > ?
          AND NOT EXISTS (SELECT 1 FROM blocks b WHERE (b.user_id = s.owner_id AND b.blocked_id = k.viewer_id) OR (b.user_id = k.viewer_id AND b.blocked_id = s.owner_id))
        ORDER BY s.created_at
        LIMIT 1000`,
    )
      .bind(me.id, me.id, me.id, t)
      .all<{ owner_id: string; phone: string; username: string | null }>();
    // The name each owner shows me (Split Identity).
    const owners = r.results.map((x) => x.owner_id);
    const [faces, number] = await Promise.all([facesFor(env, owners, me.id), numbersFor(env, owners, me.id)]);
    return json({
      statuses: r.results.map((x) => {
        const face = faces.get(x.owner_id);
        return { ...x, phone: number(x.owner_id) ? x.phone : '', ...(face ? { name: face.name, username: null } : {}) };
      }),
    });
  }

  if (m === 'GET' && p === '/v1/status/mine') {
    const r = await env.DB.prepare(
      `SELECT s.id, s.created_at, s.allow_share, k.sealed,
              (SELECT COUNT(*) FROM status_views v WHERE v.status_id = s.id) AS views,
              (SELECT COUNT(*) FROM status_views v WHERE v.status_id = s.id AND v.liked = 1) AS likes
         FROM statuses s
         JOIN status_keys k ON k.status_id = s.id AND k.viewer_id = s.owner_id
        WHERE s.owner_id = ? AND s.expires_at > ?
        ORDER BY s.created_at`,
    )
      .bind(me.id, t)
      .all();
    return json({ statuses: r.results });
  }

  const one = p.match(/^\/v1\/status\/([\w-]+)(\/(body|view|views|like))?$/);
  if (!one) return null;
  const [, id, , sub] = one;
  const st = await env.DB.prepare('SELECT id, owner_id, expires_at FROM statuses WHERE id = ?').bind(id).first<{ id: string; owner_id: string; expires_at: number }>();
  if (!st || st.expires_at <= t) throw new HttpError(404, 'STATUS_GONE', 'This status is no longer available.');
  const mine = st.owner_id === me.id;
  // Posted before the block: hidden all the same.
  const allowed =
    mine || (!!(await env.DB.prepare('SELECT 1 FROM status_keys WHERE status_id = ? AND viewer_id = ?').bind(id, me.id).first()) && !(await blocked(env, me.id, st.owner_id)));
  if (!allowed) throw new HttpError(404, 'STATUS_GONE', 'This status is no longer available.');

  if (m === 'GET' && sub === 'body') {
    const row = await env.DB.prepare('SELECT body FROM statuses WHERE id = ?').bind(id).first<{ body: string }>();
    return json({ body: row!.body });
  }
  if (m === 'POST' && sub === 'view') {
    if (!mine) {
      const r = await env.DB.prepare('INSERT OR IGNORE INTO status_views (status_id, viewer_id, at) VALUES (?,?,?)').bind(id, me.id, t).run();
      if (r.meta.changes > 0) await push(env, st.owner_id, { type: 'status_view', statusId: id, viewer: me.id, at: t });
    }
    return json({ ok: true });
  }
  if (m === 'POST' && sub === 'like') {
    if (mine) throw new HttpError(400, 'OWN_STATUS');
    await limit(env, 'like', me.id, 300, 3600);
    const on = (await readJson<{ on: boolean }>(c.req)).on !== false;
    const old = await env.DB.prepare('SELECT liked FROM status_views WHERE status_id = ? AND viewer_id = ?').bind(id, me.id).first<{ liked: number }>();
    if ((old?.liked === 1) === on) return json({ ok: true });
    await env.DB.prepare('INSERT INTO status_views (status_id, viewer_id, at, liked) VALUES (?,?,?,?) ON CONFLICT(status_id, viewer_id) DO UPDATE SET liked = excluded.liked').bind(id, me.id, t, on ? 1 : 2).run();
    await tellOwner(env, me, id, st.owner_id, on && !old?.liked ? 'Liked your story' : '');
    return json({ ok: true });
  }
  if (m === 'GET' && sub === 'views') {
    if (!mine) throw new HttpError(403, 'NOT_YOURS');
    const r = await env.DB.prepare('SELECT viewer_id, at, liked = 1 AS liked, reshared FROM status_views WHERE status_id = ? ORDER BY at DESC').bind(id).all();
    return json({ views: r.results });
  }
  if (m === 'DELETE' && !sub) {
    if (!mine) throw new HttpError(403, 'NOT_YOURS');
    const viewers = await env.DB.prepare('SELECT viewer_id FROM status_keys WHERE status_id = ? AND viewer_id != ?').bind(id, me.id).all<{ viewer_id: string }>();
    await deleteStatuses(env, [id]);
    await Promise.all(viewers.results.slice(0, 200).map((v) => push(env, v.viewer_id, { type: 'status', from: me.id, id, deleted: true })));
    await push(env, me.id, { type: 'status', from: me.id, id, deleted: true });
    return json({ ok: true });
  }
  return null;
}

/** A like or a reshare: shown at once if the owner has the app open. `text`: also a notification. */
async function tellOwner(env: Env, me: Me, id: string, owner: string, text: string) {
  const v = await env.DB.prepare('SELECT at, liked = 1 AS liked, reshared FROM status_views WHERE status_id = ? AND viewer_id = ?').bind(id, me.id).first<{ at: number; liked: number; reshared: number }>();
  await push(env, owner, { type: 'status_view', statusId: id, viewer: me.id, at: v?.at ?? now(), liked: v?.liked ?? 0, reshared: v?.reshared ?? 0 });
  if (!text || !pushConfigured(env)) return;
  await enqueue(env, [{ t: 'notify', body: text, data: { type: 'story', chat: me.id, from: me.id, story: id }, to: [{ user: owner, title: await shownName(env, me, owner) }] }]);
}

export async function deleteStatuses(env: Env, ids: string[]) {
  for (let i = 0; i < ids.length; i += 30) {
    const chunk = ids.slice(i, i + 30);
    const q = chunk.map(() => '?').join(',');
    const films = await env.DB.prepare(`SELECT media FROM statuses WHERE media IS NOT NULL AND id IN (${q})`).bind(...chunk).all<{ media: string }>();
    await env.DB.batch([
      env.DB.prepare(`DELETE FROM status_keys WHERE status_id IN (${q})`).bind(...chunk),
      env.DB.prepare(`DELETE FROM status_views WHERE status_id IN (${q})`).bind(...chunk),
      env.DB.prepare(`DELETE FROM statuses WHERE id IN (${q})`).bind(...chunk),
    ]);
    await dropMedia(env, films.results.map((x) => x.media));
  }
}

/** Hourly: remove statuses older than 24 hours. */
export async function expireStatuses(env: Env) {
  const r = await env.DB.prepare('SELECT id FROM statuses WHERE expires_at <= ? LIMIT 2000').bind(now()).all<{ id: string }>();
  await deleteStatuses(env, r.results.map((x) => x.id));
}

export async function deleteUserStatuses(env: Env, userId: string) {
  const r = await env.DB.prepare('SELECT id FROM statuses WHERE owner_id = ?').bind(userId).all<{ id: string }>();
  await deleteStatuses(env, r.results.map((x) => x.id));
  await env.DB.prepare('DELETE FROM status_keys WHERE viewer_id = ?').bind(userId).run();
  await env.DB.prepare('DELETE FROM status_views WHERE viewer_id = ?').bind(userId).run();
}

/** After a block: their stories disappear from each other's screens now, not at the next refresh. */
export async function hideStories(env: Env, a: string, b: string) {
  const r = await env.DB.prepare('SELECT s.id, s.owner_id, k.viewer_id FROM statuses s JOIN status_keys k ON k.status_id = s.id WHERE s.expires_at > ?1 AND ((s.owner_id = ?2 AND k.viewer_id = ?3) OR (s.owner_id = ?3 AND k.viewer_id = ?2)) LIMIT 200')
    .bind(now(), a, b)
    .all<{ id: string; owner_id: string; viewer_id: string }>();
  await Promise.all(r.results.map((x) => push(env, x.viewer_id, { type: 'status', from: x.owner_id, id: x.id, deleted: true })));
}
