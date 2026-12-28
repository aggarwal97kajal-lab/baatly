import { log } from './log';
import { hashPin, isCurrent, pbkdf2, pinMatches } from './pin';
import { Env, HttpError, json, now, randomId, readJson } from './util';

const RESET_WAIT_MS = 7 * 86400_000;
const TICKET_MS = 15 * 60_000;

type Row = { user_id: string; hash: string; salt: string; reset_at: number | null; fails: number; locked_until: number | null };

/** Called after the SMS code is right. Returns a ticket when the PIN is still needed. */
export async function needsPin(env: Env, userId: string, device: string): Promise<{ ticket: string; resetAt: number | null } | null> {
  const r = await env.DB.prepare('SELECT * FROM two_step WHERE user_id = ?').bind(userId).first<Row>();
  if (!r) return null;
  if (r.reset_at != null && r.reset_at <= now()) {
    // Waited 7 days after "Forgot PIN": PIN is switched off.
    await env.DB.prepare('DELETE FROM two_step WHERE user_id = ?').bind(userId).run();
    return null;
  }
  const id = randomId();
  await env.DB.prepare('DELETE FROM pin_tickets WHERE expires_at < ?').bind(now()).run();
  await env.DB.prepare('INSERT INTO pin_tickets (id, user_id, device, expires_at) VALUES (?,?,?,?)').bind(id, userId, device, now() + TICKET_MS).run();
  return { ticket: id, resetAt: r.reset_at };
}

/**
 * Replaces a PIN's hash by Argon2id. Runs after the reply: if this server isn't allowed
 * enough computing time for it, the old hash simply stays and the PIN keeps working.
 */
async function upgrade(env: Env, userId: string, pin: string, salt: string, old: string) {
  const hash = await hashPin(env, pin, salt);
  await env.DB.prepare('UPDATE two_step SET hash = ? WHERE user_id = ? AND hash = ?').bind(hash, userId, old).run();
}

/** Throws unless `pin` is this person's PIN, or they have none. */
export async function checkPin(env: Env, userId: string, pin: string, later?: (p: Promise<unknown>) => void) {
  const r = await env.DB.prepare('SELECT * FROM two_step WHERE user_id = ?').bind(userId).first<Row>();
  if (!r) return;
  if (!/^\d{6}$/.test(pin)) throw new HttpError(400, 'NEED_PIN', 'Enter your 6-digit PIN.');
  if (r.locked_until && r.locked_until > now()) {
    const mins = Math.ceil((r.locked_until - now()) / 60000);
    throw new HttpError(429, 'PIN_LOCKED', `Too many wrong PINs. Try again in ${mins} min.`);
  }
  // Counted before checking, in one step: many guesses sent at the same moment can't slip under the limit.
  const n = await env.DB.prepare('UPDATE two_step SET fails = fails + 1 WHERE user_id = ? AND fails = ? RETURNING fails').bind(userId, r.fails).first<{ fails: number }>();
  if (!n) throw new HttpError(429, 'SLOW_DOWN', 'Please try again.');
  if (!(await pinMatches(env, pin, r.salt, r.hash))) {
    const fails = n.fails;
    const lock = fails >= 5 ? now() + Math.min(24 * 3600_000, 2 ** (fails - 5) * 3600_000) : null;
    if (lock) await env.DB.prepare('UPDATE two_step SET locked_until = ? WHERE user_id = ?').bind(lock, userId).run();
    log.warn('wrong PIN', { user: userId, fails });
    throw new HttpError(400, 'WRONG_PIN', fails >= 5 ? 'Wrong PIN. Locked for a while.' : 'Wrong PIN');
  }
  if (!isCurrent(env, r.hash)) {
    const up = upgrade(env, userId, pin, r.salt, r.hash);
    later ? later(up) : await up;
  }
  await env.DB.prepare('UPDATE two_step SET fails = 0, locked_until = NULL, reset_at = NULL WHERE user_id = ?').bind(userId).run();
}

/** POST /v1/auth/pin {ticket, pin} → user id when right. */
export async function checkPinTicket(env: Env, ticket: string, pin: string, later?: (p: Promise<unknown>) => void): Promise<{ userId: string; device: string }> {
  const t = await env.DB.prepare('SELECT * FROM pin_tickets WHERE id = ?').bind(ticket).first<{ user_id: string; device: string; expires_at: number }>();
  if (!t || t.expires_at < now()) throw new HttpError(400, 'TICKET_EXPIRED', 'Please verify your number again.');
  await checkPin(env, t.user_id, pin, later);
  await env.DB.prepare('DELETE FROM pin_tickets WHERE id = ?').bind(ticket).run();
  return { userId: t.user_id, device: t.device };
}

/** POST /v1/auth/pin/reset {ticket}: start the 7-day wait. */
export async function startPinReset(env: Env, c: { req: Request }) {
  const b = await readJson<{ ticket: string }>(c.req);
  const t = await env.DB.prepare('SELECT * FROM pin_tickets WHERE id = ?').bind(String(b.ticket ?? '')).first<{ user_id: string; expires_at: number }>();
  if (!t || t.expires_at < now()) throw new HttpError(400, 'TICKET_EXPIRED', 'Please verify your number again.');
  const r = await env.DB.prepare('SELECT reset_at FROM two_step WHERE user_id = ?').bind(t.user_id).first<{ reset_at: number | null }>();
  let at = r?.reset_at ?? null;
  if (r && at == null) {
    at = now() + RESET_WAIT_MS;
    await env.DB.prepare('UPDATE two_step SET reset_at = ? WHERE user_id = ?').bind(at, t.user_id).run();
  }
  return json({ resetAt: at });
}

/** Signed-in: GET/PUT/DELETE /v1/me/two-step */
export async function twoStepRoute(c: { req: Request; env: Env; later?: (p: Promise<unknown>) => void }, userId: string, m: string): Promise<Response> {
  const env = c.env;
  if (m === 'GET') {
    const r = await env.DB.prepare('SELECT reset_at FROM two_step WHERE user_id = ?').bind(userId).first<{ reset_at: number | null }>();
    return json({ enabled: !!r });
  }
  if (m === 'PUT') {
    const b = await readJson<{ pin: string }>(c.req);
    const pin = String(b.pin ?? '');
    if (!/^\d{6}$/.test(pin)) throw new HttpError(400, 'BAD_PIN', 'PIN must be 6 digits');
    const salt = randomId();
    const hash = await pbkdf2(pin, salt);
    await env.DB.prepare(
      'INSERT INTO two_step (user_id, hash, salt) VALUES (?,?,?) ON CONFLICT(user_id) DO UPDATE SET hash = excluded.hash, salt = excluded.salt, reset_at = NULL, fails = 0, locked_until = NULL',
    ).bind(userId, hash, salt).run();
    const up = upgrade(env, userId, pin, salt, hash);
    c.later ? c.later(up) : await up;
    return json({ ok: true });
  }
  if (m === 'DELETE') {
    await env.DB.prepare('DELETE FROM two_step WHERE user_id = ?').bind(userId).run();
    return json({ ok: true });
  }
  throw new HttpError(405, 'METHOD');
}
