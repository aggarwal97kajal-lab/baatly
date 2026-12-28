import { log } from './log';
import type { Env } from './util';
import { b64url, deliveredKey, fetchT } from './util';

/**
 * Firebase Cloud Messaging (HTTP v1). Credentials come from the
 * FCM_SERVICE_ACCOUNT secret (the service-account JSON from Firebase).
 * Message text is never sent: E2E means the server can't read it.
 */
type ServiceAccount = { project_id: string; client_email: string; private_key: string; token_uri?: string };

let cached: { token: string; exp: number; email: string } | null = null;

function sa(env: Env): ServiceAccount | null {
  if (!env.FCM_SERVICE_ACCOUNT) return null;
  try {
    const j = JSON.parse(env.FCM_SERVICE_ACCOUNT) as ServiceAccount;
    return j.client_email && j.private_key && j.project_id ? j : null;
  } catch {
    return null;
  }
}

export function pushConfigured(env: Env) {
  return sa(env) !== null;
}

const b64u = (b: ArrayBuffer | Uint8Array) => {
  const u = b instanceof Uint8Array ? b : new Uint8Array(b);
  let s = '';
  for (const x of u) s += String.fromCharCode(x);
  return btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
};

/** Something that remembers: a person's own hub, so that a message needn't look anywhere else first. */
type Near = { get<T>(k: string): Promise<T | undefined>; put(k: string, v: unknown): Promise<void> };

async function accessToken(env: Env, a: ServiceAccount, near?: Near): Promise<string> {
  const t = Math.floor(Date.now() / 1000);
  const good = (x: typeof cached | undefined) => !!x && x.email === a.client_email && x.exp - 60 > t;
  if (good(cached)) return cached!.token;
  const mine = await near?.get<NonNullable<typeof cached>>('fcm-token');
  if (good(mine)) return (cached = mine!).token;
  // One place asks Google, which takes half a second, and does so before it is needed.
  const kept = (await env.HUB.get(env.HUB.idFromName('fcm')).fetch('https://hub/shelf').then((r) => (r.ok ? r.json() : null)).catch(() => null)) as typeof cached;
  cached = good(kept) ? kept : await freshToken(env);
  if (!cached) throw new Error('FCM auth failed');
  await near?.put('fcm-token', cached);
  return cached.token;
}

/** From Google, for an hour. */
export async function freshToken(env: Env): Promise<typeof cached> {
  const a = sa(env);
  if (!a) return null;
  const t = Math.floor(Date.now() / 1000);
  const aud = a.token_uri ?? 'https://oauth2.googleapis.com/token';
  const enc = new TextEncoder();
  const header = b64u(enc.encode(JSON.stringify({ alg: 'RS256', typ: 'JWT' })));
  const claims = b64u(
    enc.encode(JSON.stringify({ iss: a.client_email, scope: 'https://www.googleapis.com/auth/firebase.messaging', aud, iat: t, exp: t + 3600 })),
  );
  const pem = a.private_key.replace(/-----[^-]+-----/g, '').replace(/\s+/g, '');
  const der = Uint8Array.from(atob(pem), (ch) => ch.charCodeAt(0));
  const key = await crypto.subtle.importKey('pkcs8', der, { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign('RSASSA-PKCS1-v1_5', key, enc.encode(`${header}.${claims}`));
  const r = await fetchT(aud, {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion: `${header}.${claims}.${b64u(sig)}` }),
  }, 8000);
  const j = (await r.json()) as { access_token?: string; expires_in?: number; error?: string };
  if (!j.access_token) throw new Error(`FCM auth failed: ${j.error ?? r.status}`);
  return { token: j.access_token, exp: t + (j.expires_in ?? 3600), email: a.client_email };
}

/**
 * Wakes every phone of `userId` with a data-only push. The data carries the
 * still-encrypted message, so the phone decrypts it and shows the text itself;
 * Google and the server never see the plain text.
 * Returns the phones to try again later (Google was busy or didn't answer).
 */
export async function notify(env: Env, userId: string, title: string, body: string, data: Record<string, string>, only?: string[], near?: Near): Promise<string[]> {
  const a = sa(env);
  if (!a) return [];
  const [p, at] = await Promise.all([phonesOf(env, userId, near), accessToken(env, a, near)]);
  if (data.chat && data.type !== 'gone' && (p.mutes[data.chat] ?? 0) > Date.now()) return [];
  const phones = p.tokens.filter((x) => !only || only.includes(x));
  if (!phones.length) return [];
  // "from" is a reserved FCM key (the whole push is rejected), so it travels as "fromId".
  const { from, ...rest } = data;
  const payload: Record<string, string> = { ...rest, acct: userId, title, preview: body };
  if (from !== undefined) payload.fromId = String(from);
  // With this the phone can say "it is here" at once, before BAATLY itself has started.
  if (data.type === 'msg' && data.msgId && env.PUBLIC_URL) {
    const k = await deliveredKey(env, userId, String(from), data.msgId, data.group ?? '');
    if (k) Object.assign(payload, { dt: b64url(k), du: `${env.PUBLIC_URL}/v1/delivered` });
  }
  const again: string[] = [];
  await Promise.all(phones.map(async (token) => {
    const r = await fetchT(`${env.FCM_BASE ?? 'https://fcm.googleapis.com'}/v1/projects/${a.project_id}/messages:send`, {
      method: 'POST',
      headers: { authorization: `Bearer ${at}`, 'content-type': 'application/json' },
      body: JSON.stringify({
        message: {
          token,
          data: payload,
          android: { priority: 'HIGH', ttl: '2419200s' },
        },
      }),
    }, 8000).catch(() => null);
    if (!r) {
      again.push(token); // no answer in time
      return;
    }
    if (r.status === 404 || r.status === 400) {
      const t = await r.text();
      // Only forget the phone when FCM says the token itself is dead, never for a bad payload.
      if (/UNREGISTERED|registration-token-not-registered|not a valid FCM registration token/i.test(t)) {
        await env.DB.prepare('DELETE FROM push_tokens WHERE token = ?').bind(token).run();
        await phonesChanged(env, userId);
      } else {
        log.error('FCM send failed', { status: r.status, answer: t.slice(0, 300) });
      }
    } else if (!r.ok) {
      log.error('FCM send failed', { status: r.status, answer: (await r.text()).slice(0, 300) });
      if (r.status === 429 || r.status >= 500) again.push(token);
    }
  }));
  return again;
}

type Phones = { at: number; tokens: string[]; mutes: Record<string, number> };

/** Where to wake someone, and which chats they muted. Their hub keeps it; [phonesChanged] makes it look again. */
async function phonesOf(env: Env, userId: string, near?: Near): Promise<Phones> {
  const kept = await near?.get<Phones>('phones');
  if (kept && Date.now() - kept.at < 3600_000) return kept;
  const [t, m] = await env.DB.batch([
    env.DB.prepare('SELECT token FROM push_tokens WHERE user_id = ?').bind(userId),
    env.DB.prepare('SELECT peer_id, until FROM mutes WHERE user_id = ? AND until > ? LIMIT 2000').bind(userId, Date.now()),
  ]);
  const p: Phones = {
    at: Date.now(),
    tokens: (t.results as { token: string }[]).map((x) => x.token),
    mutes: Object.fromEntries((m.results as { peer_id: string; until: number }[]).map((x) => [x.peer_id, x.until])),
  };
  await near?.put('phones', p);
  return p;
}

/** After a login, a logout, a new push token or a mute. */
export const phonesChanged = (env: Env, userId: string) =>
  env.HUB.get(env.HUB.idFromName(userId))
    .fetch('https://hub/phones-changed', { method: 'POST' })
    .then(() => {}, (err) => log.error('hub not told about phones', { err }));
