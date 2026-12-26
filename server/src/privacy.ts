import type { Env } from './util';

/** m: 0 everyone, 1 my contacts, 2 my contacts except x, 3 nobody */
export type Rule = { m: number; x?: string[] };
export type Privacy = { lastSeen: Rule; online: number; photo: Rule; about: Rule };

const def: Privacy = { lastSeen: { m: 0 }, online: 0, photo: { m: 0 }, about: { m: 0 } };

function rule(v: unknown): Rule {
  const r = (v ?? {}) as Rule;
  const m = [0, 1, 2, 3].includes(Number(r.m)) ? Number(r.m) : 0;
  const x = Array.isArray(r.x) ? r.x.map(String).slice(0, 5000) : [];
  return { m, x };
}

export function cleanPrivacy(v: unknown): Privacy {
  const p = (v ?? {}) as Record<string, unknown>;
  return {
    lastSeen: rule(p.lastSeen),
    online: Number(p.online) === 1 ? 1 : 0,
    photo: rule(p.photo),
    about: rule(p.about),
  };
}

export function parsePrivacy(s: string | null | undefined): Privacy {
  try {
    return cleanPrivacy(JSON.parse(s || '{}'));
  } catch {
    return def;
  }
}

export async function privacyOf(env: Env, userId: string): Promise<Privacy> {
  const r = await env.DB.prepare('SELECT privacy FROM users WHERE id = ?').bind(userId).first<{ privacy: string }>();
  return parsePrivacy(r?.privacy);
}

export async function isContact(env: Env, owner: string, viewer: string) {
  return !!(await env.DB.prepare('SELECT 1 FROM user_contacts WHERE user_id = ? AND contact_id = ?').bind(owner, viewer).first());
}

/** Can `viewer` see something of `owner` guarded by `r`? */
export async function allowed(env: Env, owner: string, viewer: string, r: Rule): Promise<boolean> {
  if (owner === viewer) return true;
  if (r.m === 0) return true;
  if (r.m === 3) return false;
  if (!(await isContact(env, owner, viewer))) return false;
  return r.m === 1 || !(r.x ?? []).includes(viewer);
}

/** What `viewer` may see of `owner`'s presence. */
export async function presenceFor(env: Env, owner: string, viewer: string, online: boolean, lastSeen: number | null) {
  const p = await privacyOf(env, owner);
  const seeLast = await allowed(env, owner, viewer, p.lastSeen);
  const seeOnline = p.online === 1 ? seeLast : true;
  // Like WhatsApp: if you hide your last seen, you can't see others'.
  const mine = await privacyOf(env, viewer);
  return {
    online: seeOnline && online,
    lastSeen: seeLast && mine.lastSeen.m !== 3 && !online ? lastSeen : null,
  };
}

export type Face = { kind: string; name: string; about: string; photo_ver: number };

/**
 * Split Identity: the identity of `owner` that `viewer` gets. Null = the normal profile.
 * A chosen circle comes first; then "unknown", for people the owner hasn't saved.
 */
export async function faceFor(env: Env, owner: string, viewer: string): Promise<Face | null> {
  if (owner === viewer) return null;
  return env.DB.prepare(
    `SELECT kind, name, about, photo_ver FROM identities WHERE user_id = ?1 AND kind = COALESCE(
       (SELECT kind FROM identity_people WHERE user_id = ?1 AND person_id = ?2),
       CASE WHEN EXISTS (SELECT 1 FROM user_contacts WHERE user_id = ?1 AND contact_id = ?2) THEN NULL ELSE 'unknown' END)`,
  )
    .bind(owner, viewer)
    .first<Face>();
}

/** Of these people, the ones who use Split Identity (almost nobody: saves a query for each of the rest). */
export async function haveFaces(env: Env, ids: string[]): Promise<Set<string>> {
  const out = new Set<string>();
  for (let i = 0; i < ids.length; i += 90) {
    const part = ids.slice(i, i + 90);
    const r = await env.DB.prepare(`SELECT DISTINCT user_id FROM identities WHERE user_id IN (${part.map(() => '?').join(',')})`).bind(...part).all<{ user_id: string }>();
    for (const x of r.results) out.add(x.user_id);
  }
  return out;
}

/** The name to show `viewer` in a notification from `me`; in a group, the one chosen there. */
export async function shownName(env: Env, me: { id: string; name: string; phone: string }, viewer: string, group?: string): Promise<string> {
  if (group) {
    const g = await env.DB.prepare(
      `SELECT gm.identity, i.name FROM group_members gm LEFT JOIN identities i ON i.user_id = gm.user_id AND i.kind = gm.identity
        WHERE gm.group_id = ? AND gm.user_id = ?`,
    )
      .bind(group, me.id)
      .first<{ identity: string | null; name: string | null }>();
    if (g?.identity === 'main') return me.name || me.phone;
    if (g?.name) return g.name;
  }
  return (await faceFor(env, me.id, viewer))?.name || me.name || me.phone;
}

type Row = { id: string; name?: string; username?: string | null; about?: string | null; photo_ver?: number | null };

/** What `viewer` may see of a person: the identity meant for them, minus the about/photo Privacy hides. */
export async function publicView<T extends Row>(env: Env, row: T, viewer: string, hasFace = true): Promise<T> {
  const p = await privacyOf(env, row.id);
  const out = { ...row };
  const face = hasFace ? await faceFor(env, row.id, viewer) : null;
  if (face) {
    if ('name' in row) out.name = face.name;
    out.about = face.about;
    out.photo_ver = face.photo_ver;
    // The username is the same everywhere and may give the real name away.
    if ('username' in row) out.username = null;
  }
  if (!(await allowed(env, row.id, viewer, p.about))) out.about = '';
  if (!(await allowed(env, row.id, viewer, p.photo))) out.photo_ver = 0;
  return out;
}
