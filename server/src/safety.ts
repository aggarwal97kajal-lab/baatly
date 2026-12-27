import { hideStories } from './status';
import { Env, HttpError, json, now, randomId, readJson } from './util';

type Me = { id: string };
type Ctx = { req: Request; env: Env; url: URL };

/** Has `a` blocked `b` (or the other way round)? */
export async function blocked(env: Env, a: string, b: string) {
  return !!(await env.DB.prepare('SELECT 1 FROM blocks WHERE (user_id = ? AND blocked_id = ?) OR (user_id = ? AND blocked_id = ?)').bind(a, b, b, a).first());
}

/** Fixed-window limit: at most `max` actions per `windowSec`. */
export async function limit(env: Env, what: string, user: string, max: number, windowSec: number, why = "You're sending too fast. Please wait a moment.") {
  const win = Math.floor(Date.now() / 1000 / windowSec);
  const k = `${what}:${user}:${win}`;
  const r = await env.DB.prepare(
    'INSERT INTO rate_limits (k, n, expires) VALUES (?, 1, ?) ON CONFLICT(k) DO UPDATE SET n = n + 1 RETURNING n',
  )
    .bind(k, (win + 1) * windowSec * 1000)
    .first<{ n: number }>();
  if ((r?.n ?? 0) > max) throw new HttpError(429, 'SLOW_DOWN', why);
}

/** Both people's hubs remember whether they may message each other: make them ask again. */
async function forgetGate(env: Env, a: string, b: string) {
  await Promise.all(
    [[a, b], [b, a]].map(([u, other]) =>
      env.HUB.get(env.HUB.idFromName(u)).fetch('https://hub/gate-reset', { method: 'POST', body: JSON.stringify({ other }) }).then(() => {}, () => {}),
    ),
  );
}

export async function cleanupRateLimits(env: Env) {
  await env.DB.prepare('DELETE FROM rate_limits WHERE expires < ?').bind(now()).run();
}

const DAY = 86_400_000;
/**
 * Once a night: what nobody needs any more. The table and which rows; ?1 is now.
 * Messages nobody collected for 60 days belong to phones that are gone.
 */
const OLD: [string, string][] = [
  ['inbox', `created_at < ?1 - ${60 * DAY}`],
  ['calls', `created_at < ?1 - ${30 * DAY}`],
  ['adhoc_call_members', `call_id IN (SELECT id FROM group_calls WHERE created_at < ?1 - ${30 * DAY})`],
  ['group_call_members', `joined_at < ?1 - ${30 * DAY}`],
  ['group_calls', `created_at < ?1 - ${30 * DAY}`],
  ['otp_requests', `created_at < ?1 - ${7 * DAY}`],
  ['challenges', 'expires_at < ?1'],
  ['pin_tickets', 'expires_at < ?1'],
  ['mutes', 'until < ?1'],
];

export async function cleanOld(env: Env) {
  for (const [table, old] of OLD) {
    // In pieces: the database stops a single statement that takes too long.
    for (let i = 0; i < 20; i++) {
      const r = await env.DB.prepare(`DELETE FROM ${table} WHERE rowid IN (SELECT rowid FROM ${table} WHERE ${old} LIMIT 5000)`).bind(now()).run();
      if (r.meta.changes < 5000) break;
    }
  }
}

export async function safetyRoute(c: Ctx, me: Me, m: string, p: string): Promise<Response | null> {
  const env = c.env;
  if (m === 'GET' && p === '/v1/blocks') {
    const r = await env.DB.prepare('SELECT blocked_id FROM blocks WHERE user_id = ?').bind(me.id).all<{ blocked_id: string }>();
    return json({ blocked: r.results.map((x) => x.blocked_id) });
  }
  const b = p.match(/^\/v1\/blocks\/([\w-]+)$/);
  if (b && m === 'PUT') {
    if (b[1] === me.id) throw new HttpError(400, 'BAD_USER');
    await env.DB.prepare('INSERT OR IGNORE INTO blocks (user_id, blocked_id, created_at) VALUES (?,?,?)').bind(me.id, b[1], now()).run();
    await forgetGate(env, me.id, b[1]);
    await hideStories(env, me.id, b[1]);
    return json({ ok: true });
  }
  if (b && m === 'DELETE') {
    await env.DB.prepare('DELETE FROM blocks WHERE user_id = ? AND blocked_id = ?').bind(me.id, b[1]).run();
    await forgetGate(env, me.id, b[1]);
    return json({ ok: true });
  }
  if (m === 'POST' && p === '/v1/reports') {
    await limit(env, 'report', me.id, 20, 86400);
    const r = await readJson<{ user: string; reason?: string; evidence?: string[]; block?: boolean }>(c.req);
    const user = String(r.user ?? '');
    if (!user || user === me.id) throw new HttpError(400, 'BAD_USER');
    const evidence = (Array.isArray(r.evidence) ? r.evidence : []).map(String).slice(-5).join('\n---\n').slice(0, 5000);
    await env.DB.prepare('INSERT INTO reports (id, reporter, reported, reason, evidence, created_at) VALUES (?,?,?,?,?,?)')
      .bind(randomId(), me.id, user, String(r.reason ?? 'spam').slice(0, 100), evidence, now())
      .run();
    if (r.block) {
      await env.DB.prepare('INSERT OR IGNORE INTO blocks (user_id, blocked_id, created_at) VALUES (?,?,?)').bind(me.id, user, now()).run();
      await forgetGate(env, me.id, user);
      await hideStories(env, me.id, user);
    }
    return json({ ok: true });
  }
  return null;
}
