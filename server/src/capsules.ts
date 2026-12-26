import { limit } from './safety';
import { Env, HttpError, json, now, randomId, readJson } from './util';

type Ctx = { req: Request; env: Env; url: URL };

const MAX_AHEAD_MS = 20 * 366 * 86_400_000;

/**
 * Chat Capsules. The phone locks the capsule with a random key and leaves that
 * key here; it is given out only once the date has come by the server's clock,
 * so changing the date on a phone opens nothing.
 */
export async function capsuleRoute(c: Ctx, me: { id: string }, m: string, p: string): Promise<Response | null> {
  const env = c.env;
  if (m === 'POST' && p === '/v1/capsules') {
    await limit(env, 'capsule', me.id, 30, 3600);
    const b = await readJson<{ key: string; openAt: number }>(c.req);
    const key = String(b.key ?? '');
    const openAt = Math.floor(Number(b.openAt));
    const t = now();
    if (!/^[\w+/=-]{40,64}$/.test(key)) throw new HttpError(400, 'BAD_KEY');
    if (!(openAt > t) || openAt > t + MAX_AHEAD_MS) throw new HttpError(400, 'BAD_DATE', 'Choose a date in the future.');
    const id = randomId(18);
    await env.DB.prepare('INSERT INTO capsules (id, key, open_at, created_at, owner_id) VALUES (?,?,?,?,?)').bind(id, key, openAt, t, me.id).run();
    return json({ id });
  }
  const g = p.match(/^\/v1\/capsules\/([\w-]+)$/);
  if (m === 'GET' && g) {
    const r = await env.DB.prepare('SELECT key, open_at FROM capsules WHERE id = ?').bind(g[1]).first<{ key: string; open_at: number }>();
    if (!r) throw new HttpError(404, 'CAPSULE_NOT_FOUND', 'This capsule no longer exists.');
    return json(now() >= r.open_at ? { open: true, key: r.key } : { open: false, openAt: r.open_at });
  }
  return null;
}
