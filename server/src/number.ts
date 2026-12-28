import { deliverMany, profileChanged } from './chat';
import { groupEvent } from './groups';
import { numbersFor } from './privacy';
import { limit } from './safety';
import { checkPin } from './twostep';
import { Env, HttpError, json, normalisePhone, now, readJson } from './util';

type Ctx = { req: Request; env: Env; url: URL; later?: (p: Promise<unknown>) => void };
type Me = { id: string; phone: string };
/** Sends a code / checks it. In index.ts, shared with logging in. */
type Otp = {
  start: (c: Ctx, phone: string, forUser: string) => Promise<Response>;
  finish: (c: Ctx, requestId: string, code: string, forUser: string) => Promise<string>;
};

const TAKEN = () => new HttpError(409, 'NUMBER_TAKEN', 'This number already has a BAATLY account. Log in with that number and delete that account first.');
const owned = (env: Env, phone: string) => env.DB.prepare('SELECT id FROM users WHERE phone = ?').bind(phone).first<{ id: string }>();

/** Changing the number of an account. Everything else hangs on the account's id, so nothing has to be moved. */
export async function numberRoute(c: Ctx, me: Me, m: string, p: string, otp: Otp): Promise<Response | null> {
  const env = c.env;

  if (m === 'POST' && p === '/v1/me/number/send') {
    const b = await readJson<{ countryCode: string; number: string; pin?: string }>(c.req);
    const phone = normalisePhone(b.countryCode, b.number);
    if (phone === me.phone) throw new HttpError(400, 'SAME_NUMBER', 'This is your number already.');
    // Also stops someone from trying out numbers here.
    await limit(env, 'number', me.id, 6, 86400, 'You tried this too often. Please try again tomorrow.');
    await checkPin(env, me.id, String(b.pin ?? ''), c.later);
    if (await owned(env, phone)) throw TAKEN();
    return otp.start(c, phone, me.id);
  }

  if (m === 'POST' && p === '/v1/me/number') {
    const b = await readJson<{ requestId: string; code: string; tell?: string[] }>(c.req);
    const phone = await otp.finish(c, String(b.requestId ?? ''), String(b.code ?? ''), me.id);
    if (await owned(env, phone)) throw TAKEN();
    try {
      await env.DB.prepare('UPDATE users SET phone = ?, updated_at = ? WHERE id = ?').bind(phone, now(), me.id).run();
    } catch {
      throw TAKEN(); // somebody joined with it this very second
    }
    const tell = [...new Set((Array.isArray(b.tell) ? b.tell : []).map(String))].filter((x) => x !== me.id).slice(0, 1000);
    const job = told(env, me.id, phone, tell);
    if (c.later) c.later(job);
    else await job;
    return json({ phone });
  }
  return null;
}

/** Those I chose get to know it, my groups too. The new number itself only goes to people who may see my number. */
async function told(env: Env, me: string, phone: string, tell: string[]) {
  const r = await env.DB.prepare(
    `SELECT id FROM users WHERE id IN (SELECT value FROM json_each(?1)) AND NOT EXISTS (SELECT 1 FROM blocks b WHERE (b.user_id = users.id AND b.blocked_id = ?2) OR (b.user_id = ?2 AND b.blocked_id = users.id))`,
  )
    .bind(JSON.stringify(tell), me)
    .all<{ id: string }>();
  const items: { to: string; event: Record<string, unknown> }[] = [];
  for (let i = 0; i < r.results.length; i += 20) {
    items.push(
      ...(await Promise.all(
        r.results.slice(i, i + 20).map(async ({ id }) => ({ to: id, event: { type: 'number', user: me, phone: (await numbersFor(env, [me], id))(me) ? phone : '' } })),
      )),
    );
  }
  await deliverMany(env, items);
  await profileChanged(env, me);
  const groups = await env.DB.prepare('SELECT group_id FROM group_members WHERE user_id = ?').bind(me).all<{ group_id: string }>();
  for (const g of groups.results) await groupEvent(env, g.group_id, { action: tell.length ? 'number' : 'number_quiet', actor: me, targets: [me] });
}
