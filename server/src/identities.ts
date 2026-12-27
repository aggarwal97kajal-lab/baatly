import { profileChanged } from './chat';
import { groupEvent } from './groups';
import { limit } from './safety';
import { Env, HttpError, json, now, readJson } from './util';

type Me = { id: string };
type Ctx = { req: Request; env: Env; later?: (p: Promise<unknown>) => void };

const CIRCLES = ['family', 'friends', 'office'];
const KINDS = [...CIRCLES, 'unknown'];

async function all(env: Env, me: string) {
  const [i, p, g] = await Promise.all([
    env.DB.prepare('SELECT kind, name, about, photo_ver, cover_ver FROM identities WHERE user_id = ?').bind(me).all(),
    env.DB.prepare('SELECT person_id, kind FROM identity_people WHERE user_id = ?').bind(me).all<{ person_id: string; kind: string }>(),
    env.DB.prepare('SELECT group_id, identity FROM group_members WHERE user_id = ? AND identity IS NOT NULL').bind(me).all<{ group_id: string; identity: string }>(),
  ]);
  return json({
    identities: i.results,
    people: Object.fromEntries(p.results.map((x) => [x.person_id, x.kind])),
    groups: Object.fromEntries(g.results.map((x) => [x.group_id, x.identity])),
  });
}

/** Split Identity: my own identities and who is in which circle. Only I can read these. */
export async function identityRoute(c: Ctx, me: Me, m: string, p: string): Promise<Response | null> {
  const env = c.env;
  const bg = (x: Promise<unknown>) => (c.later ? c.later(x) : x);
  if (m === 'GET' && p === '/v1/me/identities') return all(env, me.id);

  // Put one person into a circle, or (null) out of it.
  if (m === 'PUT' && p === '/v1/me/identities/person') {
    const b = await readJson<{ id: string; kind: string | null }>(c.req);
    const id = String(b.id ?? '');
    if (!id || id === me.id) throw new HttpError(400, 'BAD_PERSON');
    if (b.kind == null) {
      await env.DB.prepare('DELETE FROM identity_people WHERE user_id = ? AND person_id = ?').bind(me.id, id).run();
    } else {
      if (!CIRCLES.includes(b.kind) || !(await env.DB.prepare('SELECT 1 FROM identities WHERE user_id = ? AND kind = ?').bind(me.id, b.kind).first())) {
        throw new HttpError(400, 'NO_IDENTITY', 'Set up this identity first.');
      }
      await env.DB.prepare('INSERT OR REPLACE INTO identity_people (user_id, person_id, kind) VALUES (?,?,?)').bind(me.id, id, b.kind).run();
    }
    bg(profileChanged(env, me.id, [id]));
    return all(env, me.id);
  }

  const k = p.match(/^\/v1\/me\/identities\/(\w+)(\/photo|\/cover)?$/);
  if (!k || !KINDS.includes(k[1])) return null;
  const kind = k[1];

  if (m === 'GET' && k[2] === '/cover') {
    const r = await env.DB.prepare('SELECT photo FROM identity_covers WHERE user_id = ? AND kind = ?').bind(me.id, kind).first<{ photo: string }>();
    if (!r) throw new HttpError(404, 'NO_COVER');
    return json({ photo: r.photo });
  }

  if (m === 'GET' && k[2]) {
    const r = await env.DB.prepare('SELECT photo, photo_ver FROM identities WHERE user_id = ? AND kind = ?').bind(me.id, kind).first<{ photo: string | null; photo_ver: number }>();
    if (!r?.photo) throw new HttpError(404, 'NO_PHOTO');
    return json({ photo: r.photo, ver: r.photo_ver });
  }

  if (m === 'PUT' && k[2] === '/cover') {
    await limit(env, 'identity', me.id, 60, 3600);
    const photo = (await readJson<{ photo: string | null }>(c.req)).photo;
    if (photo !== null && (typeof photo !== 'string' || photo.length < 100 || photo.length > 1_200_000)) throw new HttpError(413, 'PHOTO_TOO_LARGE', 'This photo is too large.');
    if (!(await env.DB.prepare('SELECT 1 FROM identities WHERE user_id = ? AND kind = ?').bind(me.id, kind).first())) throw new HttpError(400, 'NO_IDENTITY', 'Set up this identity first.');
    await env.DB.batch([
      photo === null
        ? env.DB.prepare('DELETE FROM identity_covers WHERE user_id = ? AND kind = ?').bind(me.id, kind)
        : env.DB.prepare('INSERT OR REPLACE INTO identity_covers (user_id, kind, photo) VALUES (?,?,?)').bind(me.id, kind, photo),
      env.DB.prepare('UPDATE identities SET cover_ver = ? WHERE user_id = ? AND kind = ?').bind(photo === null ? 0 : now(), me.id, kind),
    ]);
    const who = await env.DB.prepare('SELECT person_id FROM identity_people WHERE user_id = ? AND kind = ?').bind(me.id, kind).all<{ person_id: string }>();
    bg(profileChanged(env, me.id, who.results.map((x) => x.person_id)));
    return all(env, me.id);
  }

  if (m === 'PUT' && !k[2]) {
    // photo: base64 = new one, null = none, left out = keep.
    const b = await readJson<{ name: string; about?: string; photo?: string | null; people?: string[] }>(c.req);
    await limit(env, 'identity', me.id, 60, 3600);
    const name = String(b.name ?? '').trim().slice(0, 60);
    if (!name) throw new HttpError(400, 'NAME_REQUIRED', 'Enter a name.');
    const about = String(b.about ?? '').trim().slice(0, 140);
    if (typeof b.photo === 'string' && (b.photo.length < 100 || b.photo.length > 1_200_000)) throw new HttpError(413, 'PHOTO_TOO_LARGE', 'This photo is too large.');
    const stmts = [
      env.DB.prepare('INSERT INTO identities (user_id, kind, name, about) VALUES (?,?,?,?) ON CONFLICT(user_id, kind) DO UPDATE SET name = excluded.name, about = excluded.about').bind(me.id, kind, name, about),
    ];
    // Versions are times: never the same for two photos, so phones always notice a switch.
    if (b.photo !== undefined) stmts.push(env.DB.prepare('UPDATE identities SET photo = ?, photo_ver = ? WHERE user_id = ? AND kind = ?').bind(b.photo, b.photo ? now() : 0, me.id, kind));
    const before = await env.DB.prepare('SELECT person_id FROM identity_people WHERE user_id = ? AND kind = ?').bind(me.id, kind).all<{ person_id: string }>();
    if (Array.isArray(b.people) && CIRCLES.includes(kind)) {
      stmts.push(env.DB.prepare('DELETE FROM identity_people WHERE user_id = ? AND kind = ?').bind(me.id, kind));
      for (const id of [...new Set(b.people.map(String))].filter((x) => x !== me.id).slice(0, 2000)) {
        stmts.push(env.DB.prepare('INSERT OR REPLACE INTO identity_people (user_id, person_id, kind) VALUES (?,?,?)').bind(me.id, id, kind));
      }
    }
    for (let i = 0; i < stmts.length; i += 50) await env.DB.batch(stmts.slice(i, i + 50));
    bg(tell(env, me.id, kind, before.results.map((x) => x.person_id)));
    return all(env, me.id);
  }

  if (m === 'DELETE' && !k[2]) {
    const before = await env.DB.prepare('SELECT person_id FROM identity_people WHERE user_id = ? AND kind = ?').bind(me.id, kind).all<{ person_id: string }>();
    const groups = await groupsAs(env, me.id, kind);
    await env.DB.batch([
      env.DB.prepare('DELETE FROM identities WHERE user_id = ? AND kind = ?').bind(me.id, kind),
      env.DB.prepare('DELETE FROM identity_covers WHERE user_id = ? AND kind = ?').bind(me.id, kind),
      env.DB.prepare('DELETE FROM identity_people WHERE user_id = ? AND kind = ?').bind(me.id, kind),
      env.DB.prepare('UPDATE group_members SET identity = NULL WHERE user_id = ? AND identity = ?').bind(me.id, kind),
    ]);
    bg(tell(env, me.id, kind, before.results.map((x) => x.person_id), groups));
    return all(env, me.id);
  }
  return null;
}

async function groupsAs(env: Env, me: string, kind: string) {
  const r = await env.DB.prepare('SELECT group_id FROM group_members WHERE user_id = ? AND identity = ?').bind(me, kind).all<{ group_id: string }>();
  return r.results.map((x) => x.group_id);
}

async function tell(env: Env, me: string, kind: string, before: string[], groups?: string[]) {
  await profileChanged(env, me, before);
  for (const g of groups ?? (await groupsAs(env, me, kind))) await groupEvent(env, g, { action: 'identity', actor: me });
}
