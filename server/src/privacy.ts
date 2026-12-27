import type { Env } from './util';

/** m: 0 everyone, 1 my contacts, 2 my contacts except x, 3 nobody */
export type Rule = { m: number; x?: string[] };
/** find: 1 = people can find me by my username. */
export type Privacy = { lastSeen: Rule; online: number; photo: Rule; about: Rule; find: number };

const def: Privacy = { lastSeen: { m: 0 }, online: 0, photo: { m: 0 }, about: { m: 0 }, find: 1 };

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
    find: p.find === 0 ? 0 : 1,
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

/** Did `from` find `owner` by username, and hasn't been accepted (or saved) yet? */
export async function waiting(env: Env, owner: string, from: string): Promise<boolean> {
  return !!(await env.DB.prepare('SELECT 1 FROM dm_requests WHERE user_id = ?1 AND from_id = ?2 AND ok = 0 AND NOT EXISTS (SELECT 1 FROM user_contacts WHERE user_id = ?1 AND contact_id = ?2)').bind(owner, from).first());
}

/**
 * Whose number `viewer` may see: people who saved the viewer's number (unless the viewer found them by username). And people whose
 * number the viewer has saved: they know it already (that list is made from numbers only).
 */
export async function numbersFor(env: Env, owners: string[], viewer: string): Promise<(owner: string) => boolean> {
  const rows = await inChunks(owners, async (ids) =>
    (
      await env.DB.prepare(
        `SELECT user_id AS id FROM user_contacts c WHERE contact_id = ?1 AND user_id IN (SELECT value FROM json_each(?2))
           AND NOT EXISTS (SELECT 1 FROM dm_requests r WHERE r.user_id = c.user_id AND r.from_id = ?1 AND r.found = 1)
         UNION SELECT contact_id FROM user_contacts WHERE user_id = ?1 AND contact_id IN (SELECT value FROM json_each(?2))`,
      )
        .bind(viewer, JSON.stringify(ids))
        .all<{ id: string }>()
    ).results,
  );
  const ok = new Set([viewer, ...rows.map((x) => x.id)]);
  return (owner) => ok.has(owner);
}

/** What `viewer` may see of `owner`'s presence. */
export async function presenceFor(env: Env, owner: string, viewer: string, online: boolean, lastSeen: number | null) {
  if (await waiting(env, owner, viewer)) return { online: false, lastSeen: null, hidden: true };
  const p = await privacyOf(env, owner);
  const seeLast = await allowed(env, owner, viewer, p.lastSeen);
  const seeOnline = p.online === 1 ? seeLast : true;
  // Like WhatsApp: if you hide your last seen, you can't see others'.
  const mine = await privacyOf(env, viewer);
  return {
    online: seeOnline && online,
    lastSeen: seeLast && mine.lastSeen.m !== 3 && !online ? lastSeen : null,
    // Then "Send when online" isn't offered: the message going out would tell what they hide.
    ...(seeLast && seeOnline ? {} : { hidden: true }),
  };
}

export type Face = { kind: string; name: string; about: string; photo_ver: number; cover_ver: number };

async function inChunks<T, R>(ids: T[], run: (part: T[]) => Promise<R[]>): Promise<R[]> {
  const out: R[] = [];
  const all = [...new Set(ids)];
  for (let i = 0; i < all.length; i += 90) out.push(...(await run(all.slice(i, i + 90))));
  return out;
}

/** What each of these people lets `viewer` see: one query for all of them, not one each. */
async function rulesOf(env: Env, owners: string[], viewer: string) {
  const rows = await inChunks(owners, async (ids) =>
    (
      await env.DB.prepare(
        `SELECT u.id, u.privacy, EXISTS (SELECT 1 FROM user_contacts c WHERE c.user_id = u.id AND c.contact_id = ?) AS saved FROM users u WHERE u.id IN (${ids.map(() => '?').join(',')})`,
      )
        .bind(viewer, ...ids)
        .all<{ id: string; privacy: string; saved: number }>()
    ).results,
  );
  const m = new Map(rows.map((x) => [x.id, { privacy: parsePrivacy(x.privacy), saved: x.saved === 1 }]));
  return (owner: string, what: 'lastSeen' | 'photo' | 'about') => {
    const x = m.get(owner);
    const r = (x?.privacy ?? def)[what];
    if (owner === viewer || r.m === 0) return true;
    return r.m !== 3 && !!x?.saved && (r.m === 1 || !(r.x ?? []).includes(viewer));
  };
}

/** May `viewer` see these people's photos? */
export async function photoAllowed(env: Env, owners: string[], viewer: string) {
  const ok = owners.length ? await rulesOf(env, owners, viewer) : () => false;
  return (owner: string) => ok(owner, 'photo');
}

/** Everyone who has me saved and sees my main photo: not hidden by Privacy, no other identity for them. */
export async function photoViewers(env: Env, me: string): Promise<string[]> {
  const rule = (await privacyOf(env, me)).photo;
  if (rule.m === 3) return [];
  const [who, mine, circle, kinds, blocks] = await env.DB.batch([
    env.DB.prepare('SELECT user_id AS id FROM user_contacts WHERE contact_id = ? LIMIT 1000').bind(me),
    env.DB.prepare('SELECT contact_id AS id FROM user_contacts WHERE user_id = ?').bind(me),
    env.DB.prepare('SELECT p.person_id AS id FROM identity_people p JOIN identities i ON i.user_id = p.user_id AND i.kind = p.kind WHERE p.user_id = ?').bind(me),
    env.DB.prepare("SELECT kind AS id FROM identities WHERE user_id = ? AND kind = 'unknown'").bind(me),
    env.DB.prepare('SELECT blocked_id AS id FROM blocks WHERE user_id = ?').bind(me),
  ]);
  const set = (r: { results: unknown[] }) => new Set((r.results as { id: string }[]).map((x) => x.id));
  const [saved, other, off] = [set(mine), set(circle), set(blocks)];
  return [...set(who)].filter(
    (v) => v !== me && !other.has(v) && !off.has(v) && (saved.has(v) || !kinds.results.length) && (rule.m === 0 || (saved.has(v) && (rule.m === 1 || !(rule.x ?? []).includes(v)))),
  );
}

/**
 * Split Identity: the identity of each owner that `viewer` gets. Missing = the normal profile.
 * A chosen circle comes first; then "unknown", for people the owner hasn't saved.
 */
export async function facesFor(env: Env, owners: string[], viewer: string): Promise<Map<string, Face>> {
  const rows = await inChunks(owners.filter((o) => o !== viewer), async (ids) =>
    (
      await env.DB.prepare(
        `SELECT i.user_id, i.kind, i.name, i.about, i.photo_ver, i.cover_ver FROM identities i WHERE i.user_id IN (${ids.map(() => '?').join(',')}) AND i.kind = COALESCE(
           (SELECT p.kind FROM identity_people p WHERE p.user_id = i.user_id AND p.person_id = ?),
           CASE WHEN EXISTS (SELECT 1 FROM user_contacts c WHERE c.user_id = i.user_id AND c.contact_id = ?) THEN NULL ELSE 'unknown' END)`,
      )
        .bind(...ids, viewer, viewer)
        .all<Face & { user_id: string }>()
    ).results,
  );
  return new Map(rows.map(({ user_id, ...face }) => [user_id, face]));
}

export async function faceFor(env: Env, owner: string, viewer: string): Promise<Face | null> {
  return (await facesFor(env, [owner], viewer)).get(owner) ?? null;
}

/** The names to show these people in a notification from `me`; in a group, the one chosen there. */
export async function shownNames(env: Env, me: { id: string; name: string; username?: string | null }, group?: string): Promise<(viewer: string) => string> {
  const main = me.name || (me.username ? `@${me.username}` : 'BAATLY user'); // never the number
  const [ids, people, saved, g] = await env.DB.batch([
    env.DB.prepare('SELECT kind, name FROM identities WHERE user_id = ?').bind(me.id),
    env.DB.prepare('SELECT person_id, kind FROM identity_people WHERE user_id = ?').bind(me.id),
    env.DB.prepare("SELECT contact_id FROM user_contacts WHERE user_id = ?1 AND EXISTS (SELECT 1 FROM identities WHERE user_id = ?1 AND kind = 'unknown')").bind(me.id),
    env.DB.prepare('SELECT identity FROM group_members WHERE group_id = ? AND user_id = ?').bind(group ?? '', me.id),
  ]);
  const name = new Map((ids.results as { kind: string; name: string }[]).map((x) => [x.kind, x.name]));
  if (!name.size) return () => main;
  const chosen = (g.results[0] as { identity: string | null } | undefined)?.identity;
  if (chosen === 'main') return () => main;
  if (chosen && name.has(chosen)) return () => name.get(chosen)!;
  const circle = new Map((people.results as { person_id: string; kind: string }[]).map((x) => [x.person_id, x.kind]));
  const known = new Set((saved.results as { contact_id: string }[]).map((x) => x.contact_id));
  return (v) => name.get(circle.get(v) ?? (known.has(v) ? '' : 'unknown')) ?? main;
}

export const shownName = async (env: Env, me: { id: string; name: string; username?: string | null }, viewer: string, group?: string) => (await shownNames(env, me, group))(viewer);

type Row = { id: string; phone?: string; name?: string; username?: string | null; about?: string | null; photo_ver?: number | null; cover_ver?: number | null };

/** What `viewer` may see of these people: the identity meant for them, minus the about/photo Privacy hides. */
export async function publicViews<T extends Row>(env: Env, rows: T[], viewer: string): Promise<T[]> {
  if (!rows.length) return [];
  const ids = rows.map((x) => x.id);
  const [ok, faces, number] = await Promise.all([rulesOf(env, ids, viewer), facesFor(env, ids, viewer), numbersFor(env, ids, viewer)]);
  return rows.map((row) => {
    const out = { ...row };
    if ('phone' in row && !number(row.id)) out.phone = '';
    const face = faces.get(row.id);
    if (face) {
      if ('name' in row) out.name = face.name;
      out.about = face.about;
      out.photo_ver = face.photo_ver;
      // This circle's own cover or none: the main one could give the main profile away.
      if ('cover_ver' in row) out.cover_ver = face.cover_ver;
      // The username is the same everywhere and may give the real name away.
      if ('username' in row) out.username = null;
    }
    if (!ok(row.id, 'about')) out.about = '';
    if (!ok(row.id, 'photo')) {
      out.photo_ver = 0;
      if ('cover_ver' in row) out.cover_ver = 0;
    }
    return out;
  });
}

export const publicView = async <T extends Row>(env: Env, row: T, viewer: string): Promise<T> => (await publicViews(env, [row], viewer))[0];
