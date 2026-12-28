import { profileChanged } from './chat';
import { limit } from './safety';
import { Env, HttpError, json, readJson } from './util';

type Me = { id: string };
type Slot = { slot: number; from_min: number; to_min: number };
type Day = { on_: number; utc_off: number; usual: string | null; shown: number };

const SLOTS = 6;
const DAY = 1440;

export const inSlot = (s: { from_min: number; to_min: number }, m: number) => (s.from_min < s.to_min ? m >= s.from_min && m < s.to_min : m >= s.from_min || m < s.to_min);

const dayOf = (env: Env, uid: string) => env.DB.prepare('SELECT on_, utc_off, usual, shown FROM day_profiles WHERE user_id = ?').bind(uid).first<Day>();

/** Another photo than their usual one is on show. */
export async function dayShown(env: Env, uid: string) {
  return ((await env.DB.prepare('SELECT shown FROM day_profiles WHERE user_id = ?').bind(uid).first<{ shown: number }>())?.shown ?? -1) >= 0;
}

/** Shows the photo of this time of day. Gives when to look again (null: never). */
export async function applyDay(env: Env, uid: string, t = Date.now()): Promise<number | null> {
  const d = await dayOf(env, uid);
  if (!d) return null;
  // A slot without a photo shows the usual one.
  const slots = (await env.DB.prepare('SELECT slot, from_min, to_min FROM day_photos WHERE user_id = ? AND photo IS NOT NULL ORDER BY slot').bind(uid).all<Slot>()).results;
  const local = t + d.utc_off * 60_000;
  const minute = Math.floor(local / 60_000) % DAY;
  const want = d.on_ ? (slots.find((s) => inSlot(s, minute))?.slot ?? -1) : -1;
  if (want !== d.shown) {
    // Versions only go up: phones that have an older one see that this is another.
    const ver = Math.floor(t / 1000);
    const stmts = [];
    if (d.shown === -1) stmts.push(env.DB.prepare('UPDATE day_profiles SET usual = (SELECT photo FROM users WHERE id = ?1) WHERE user_id = ?1').bind(uid));
    if (want === -1) {
      stmts.push(
        env.DB.prepare('UPDATE users SET photo = (SELECT usual FROM day_profiles WHERE user_id = ?1), photo_ver = CASE WHEN (SELECT usual FROM day_profiles WHERE user_id = ?1) IS NULL THEN 0 ELSE MAX(photo_ver + 1, ?2) END WHERE id = ?1').bind(uid, ver),
        env.DB.prepare('UPDATE day_profiles SET usual = NULL, shown = -1 WHERE user_id = ?').bind(uid),
      );
    } else {
      stmts.push(
        env.DB.prepare('UPDATE users SET photo = (SELECT photo FROM day_photos WHERE user_id = ?1 AND slot = ?2), photo_ver = MAX(photo_ver + 1, ?3) WHERE id = ?1').bind(uid, want, ver),
        env.DB.prepare('UPDATE day_profiles SET shown = ? WHERE user_id = ?').bind(want, uid),
      );
    }
    await env.DB.batch(stmts);
    await profileChanged(env, uid);
  }
  if (!d.on_ || !slots.length) return null;
  const wait = Math.min(...slots.flatMap((s) => [s.from_min, s.to_min]).map((m) => (m - minute + DAY) % DAY || DAY));
  return t - (((local % 60_000) + 60_000) % 60_000) + wait * 60_000 + 1000;
}

/** The person's own hub keeps the clock. */
const look = (env: Env, uid: string) => env.HUB.get(env.HUB.idFromName(uid)).fetch('https://hub/day', { method: 'POST', body: JSON.stringify({ uid }) });

async function view(env: Env, uid: string) {
  const d = await dayOf(env, uid);
  const s = await env.DB.prepare('SELECT slot, from_min AS "from", to_min AS "to", photo IS NOT NULL AS has FROM day_photos WHERE user_id = ? ORDER BY slot').bind(uid).all();
  return { on: !!d?.on_, shown: d?.shown ?? -1, slots: s.results };
}

export async function dayRoute(c: { req: Request; env: Env }, me: Me, m: string, p: string): Promise<Response | null> {
  const env = c.env;
  if (p === '/v1/me/day') {
    if (m === 'GET') return json(await view(env, me.id));
    if (m === 'PUT') {
      const b = await readJson<{ on: boolean; offset?: number }>(c.req);
      const off = Math.max(-14 * 60, Math.min(14 * 60, Math.round(Number(b.offset ?? 330)) || 0));
      await env.DB.prepare('INSERT INTO day_profiles (user_id, on_, utc_off) VALUES (?1,?2,?3) ON CONFLICT(user_id) DO UPDATE SET on_ = ?2, utc_off = ?3').bind(me.id, b.on ? 1 : 0, off).run();
      await look(env, me.id);
      return json(await view(env, me.id));
    }
    return null;
  }
  const g = p.match(/^\/v1\/me\/day\/(\d)(\/photo)?$/);
  if (!g) return null;
  const slot = Number(g[1]);
  if (slot >= SLOTS) throw new HttpError(400, 'BAD_SLOT');
  if (m === 'GET' && g[2]) {
    const r = await env.DB.prepare('SELECT photo FROM day_photos WHERE user_id = ? AND slot = ?').bind(me.id, slot).first<{ photo: string | null }>();
    if (!r?.photo) throw new HttpError(404, 'NO_PHOTO');
    return json({ photo: r.photo });
  }
  if (g[2]) return null;
  if (m === 'PUT') {
    const b = await readJson<{ from: number; to: number; photo?: string }>(c.req);
    const [from, to] = [b.from, b.to].map(Number);
    if (![from, to].every((x) => Number.isInteger(x) && x >= 0 && x < DAY) || from === to) throw new HttpError(400, 'BAD_TIME', 'The start and the end must be different.');
    if (b.photo !== undefined) {
      await limit(env, 'photo', me.id, 30, 3600);
      if (typeof b.photo !== 'string' || b.photo.length < 100 || b.photo.length > 1_200_000) throw new HttpError(413, 'PHOTO_TOO_LARGE', 'This photo is too large.');
    }
    await env.DB.prepare('INSERT INTO day_photos (user_id, slot, from_min, to_min, photo) VALUES (?1,?2,?3,?4,?5) ON CONFLICT(user_id, slot) DO UPDATE SET from_min = ?3, to_min = ?4, photo = COALESCE(?5, photo)')
      .bind(me.id, slot, from, to, b.photo ?? null)
      .run();
    // The one on show got another picture: put it up again.
    if (b.photo !== undefined) {
      const r = await env.DB.prepare('UPDATE users SET photo = ?1, photo_ver = MAX(photo_ver + 1, ?2) WHERE id = ?3 AND EXISTS (SELECT 1 FROM day_profiles WHERE user_id = ?3 AND shown = ?4)').bind(b.photo, Math.floor(Date.now() / 1000), me.id, slot).run();
      if (r.meta.changes) await profileChanged(env, me.id);
    }
  } else if (m === 'DELETE') {
    await env.DB.prepare('DELETE FROM day_photos WHERE user_id = ? AND slot = ?').bind(me.id, slot).run();
  } else {
    return null;
  }
  await look(env, me.id);
  return json(await view(env, me.id));
}
