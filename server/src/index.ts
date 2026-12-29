import { dayRoute } from './day';
import { log, logCtx } from './log';
import { mapFile, mapPass, mapsConfigured } from './maps';
import { checkHealth, record, routeOf } from './metrics';
import { adminRoute, roleOf } from './rbac';
import { esc, mail } from './support';
import { limit } from './safety';
import { identityRoute } from './identities';
import { capsuleRoute } from './capsules';
import {
  generateAuthenticationOptions,
  generateRegistrationOptions,
  verifyAuthenticationResponse,
  verifyRegistrationResponse,
} from '@simplewebauthn/server';
import type { AuthenticationResponseJSON, AuthenticatorTransportFuture, RegistrationResponseJSON } from '@simplewebauthn/server';

import { numberRoute } from './number';
import { expireWeb, webEnded, webLinkRoute, webMay, webRoute, wipeSync } from './web';
import { publicPage } from './pages';
import { checkOtp, otpBy, sendOtp } from './otp';
import {
  Env,
  HttpError,
  androidOrigins,
  b64url,
  clientIp,
  deliveredKey,
  fromB64url,
  json,
  normalisePhone,
  now,
  randomId,
  readJson,
  sha256Hex,
} from './util';
import { deliver, signOutSockets, chatRoute, profileChanged } from './chat';
import { pushConfigured } from './fcm';
import { deleteUserStatuses, expireStatuses, statusRoute } from './status';
import { expireMedia, mediaConfigured, mediaRoute } from './media';
import { groupEvent, groupRoute, joinRoute } from './groups';
import { birthdayRoute } from './birthdays';
import { callRoute } from './calls';
import { groupCallRoute } from './gcalls';
import { communityRoute } from './groups';
import { gifRoute } from './gifs';
import { supportRoute } from './support';
import { channelRoute } from './channels';
import { truecallerUser } from './truecaller';
import { checkPinTicket, needsPin, startPinReset, twoStepRoute } from './twostep';
import { cleanOld, cleanupRateLimits, safetyRoute } from './safety';

type User = { id: string; phone: string; name: string; username: string | null; about: string; created_at: number };
type Ctx = { req: Request; env: Env; url: URL; later?: (p: Promise<unknown>) => void };

const OTP_PER_PHONE_10MIN = 3;
const OTP_PER_IP_HOUR = 10;
const OTP_MAX_ATTEMPTS = 5;
const OTP_TTL_MS = 10 * 60 * 1000;
const CHALLENGE_TTL_MS = 5 * 60 * 1000;

const publicUser = (u: User) => ({ id: u.id, phone: u.phone, name: u.name, username: u.username, about: u.about });

// --------------------------------------------------------------- sessions
async function createSession(env: Env, userId: string, method: 'otp' | 'passkey', device: string) {
  const token = randomId(32);
  const id = randomId();
  // One phone per number: two would keep replacing each other's encryption key, and each miss half the messages.
  await env.DB.batch([
    env.DB.prepare('DELETE FROM sessions WHERE user_id = ?').bind(userId),
    env.DB.prepare('DELETE FROM push_tokens WHERE user_id = ?').bind(userId),
    env.DB.prepare('INSERT INTO sessions (id, user_id, token_hash, device, method, created_at, last_seen_at) VALUES (?,?,?,?,?,?,?)').bind(
      id,
      userId,
      await sha256Hex(token),
      device.slice(0, 80),
      method,
      now(),
      now(),
    ),
  ]);
  await signOutSockets(env, userId, { keep: id });
  return token;
}

async function requireUser(c: Ctx): Promise<{ user: User; sessionId: string; web: boolean }> {
  const h = c.req.headers.get('authorization') ?? '';
  const token = h.startsWith('Bearer ') ? h.slice(7) : '';
  if (!token) throw new HttpError(401, 'UNAUTHENTICATED');
  const hash = await sha256Hex(token);
  if (c.env.RL_USER && !(await c.env.RL_USER.limit({ key: hash.slice(0, 32) })).success) throw new HttpError(429, 'SLOW_DOWN', 'Too many requests. Please wait a moment.');
  const row = await c.env.DB.prepare(
    'SELECT s.id AS sid, s.last_seen_at AS seen, s.kind AS kind, u.* FROM sessions s JOIN users u ON u.id = s.user_id WHERE s.token_hash = ?',
  )
    .bind(hash)
    .first<User & { sid: string; seen: number; kind: string }>();
  if (!row) throw new HttpError(401, 'UNAUTHENTICATED');
  const { sid, seen, kind, ...user } = row;
  const web = kind === 'web';
  if (web && !webMay(c.req.method, c.url.pathname.replace(/\/+$/, ''))) throw new HttpError(403, 'PHONE_ONLY', 'Do this on your phone.');
  const ctx = logCtx.getStore();
  if (ctx) ctx.user = user.id;
  // "Last active" needn't be exact: one write in 5 minutes instead of one per request.
  if (now() - seen > 300_000) await c.env.DB.prepare('UPDATE sessions SET last_seen_at = ? WHERE id = ?').bind(now(), sid).run();
  return { user, sessionId: sid, web };
}

// --------------------------------------------------------------- OTP
async function otpSend(c: Ctx) {
  const body = await readJson<{ countryCode: string; number: string }>(c.req);
  return otpStart(c, normalisePhone(body.countryCode, body.number), null);
}

/** `forUser`: the code is to change this person's number, not to log in. */
async function otpStart(c: Ctx, phone: string, forUser: string | null) {
  const ip = clientIp(c.req);
  const t = now();
  const perPhone = await c.env.DB.prepare('SELECT COUNT(*) AS n FROM otp_requests WHERE phone = ? AND created_at > ?')
    .bind(phone, t - 10 * 60 * 1000)
    .first<{ n: number }>();
  if ((perPhone?.n ?? 0) >= OTP_PER_PHONE_10MIN) throw new HttpError(429, 'TOO_MANY_OTP', 'Too many codes requested. Please try again later.');
  if (ip) {
    const perIp = await c.env.DB.prepare('SELECT COUNT(*) AS n FROM otp_requests WHERE ip = ? AND created_at > ?')
      .bind(ip, t - 60 * 60 * 1000)
      .first<{ n: number }>();
    if ((perIp?.n ?? 0) >= OTP_PER_IP_HOUR) throw new HttpError(429, 'TOO_MANY_OTP', 'Too many codes requested. Please try again later.');
  }
  const ref = await sendOtp(c.env, phone).catch((e) => {
    // Nobody new can join until this is fixed, and only the owner can top up: tell them, not more than every 6 hours.
    if (e instanceof HttpError && e.status >= 500) {
      const why = e.message.match(/\((SMS .*)\)$/)?.[1] ?? e.code;
      c.later?.(limit(c.env, 'alert', 'sms', 1, 6 * 3600).then(() => mail(c.env, '[BAATLY alert] Login codes are not being sent', `<p>${esc(why)}</p><p>"insufficient credits" means the SMS balance is empty: top it up at your SMS company.</p>`), () => {}));
    }
    throw e;
  });
  const requestId = randomId();
  await c.env.DB.prepare('INSERT INTO otp_requests (id, phone, ip, provider_ref, created_at, for_user) VALUES (?,?,?,?,?,?)')
    .bind(requestId, phone, ip, ref, t, forUser)
    .run();
  return json({ requestId, phone, resendAfterSeconds: 30, demo: ref === 'demo' });
}

async function otpVerify(c: Ctx) {
  const body = await readJson<{ requestId: string; code: string; device?: string }>(c.req);
  return signIn(c, await otpFinish(c, String(body.requestId ?? ''), String(body.code ?? ''), null), body.device ?? '');
}

/** Checks the code. Returns the number it was sent to. */
async function otpFinish(c: Ctx, requestId: string, typed: string, forUser: string | null): Promise<string> {
  const code = typed.replace(/\D/g, '');
  if (code.length < 4 || code.length > 8) throw new HttpError(400, 'INVALID_CODE');
  const r = await c.env.DB.prepare('SELECT * FROM otp_requests WHERE id = ?')
    .bind(requestId)
    .first<{ for_user: string | null; id: string; phone: string; provider_ref: string; attempts: number; verified: number; created_at: number }>();
  if (!r || r.verified || (r.for_user ?? null) !== forUser) throw new HttpError(400, 'INVALID_REQUEST');
  if (now() - r.created_at > OTP_TTL_MS) throw new HttpError(400, 'OTP_EXPIRED', 'Code expired. Request a new one.');
  // Checked and counted in one step, so guesses sent at the same moment can't slip through.
  const counted = await c.env.DB.prepare('UPDATE otp_requests SET attempts = attempts + 1 WHERE id = ? AND attempts < ? RETURNING attempts').bind(r.id, OTP_MAX_ATTEMPTS).first();
  if (!counted) throw new HttpError(429, 'TOO_MANY_ATTEMPTS', 'Too many wrong attempts. Request a new code.');

  const result = await checkOtp(c.env, r.provider_ref, r.phone, code);
  if (result === 'expired') throw new HttpError(400, 'OTP_EXPIRED', 'Code expired. Request a new one.');
  if (result !== 'ok') throw new HttpError(400, 'WRONG_OTP', 'Incorrect code');
  await c.env.DB.prepare('UPDATE otp_requests SET verified = 1 WHERE id = ?').bind(r.id).run();
  return r.phone;
}

async function truecallerLogin(c: Ctx) {
  const b = await readJson<{ code: string; codeVerifier: string; device?: string }>(c.req);
  const t = await truecallerUser(c.env, String(b.code ?? ''), String(b.codeVerifier ?? ''));
  return signIn(c, t.phone, b.device ?? '', t.name);
}

/** The number is confirmed (SMS code or Truecaller): open its account, or make one. */
async function signIn(c: Ctx, phone: string, device: string, suggestedName = '') {
  let user = await c.env.DB.prepare('SELECT * FROM users WHERE phone = ?').bind(phone).first<User>();
  const isNew = !user;
  if (!user) {
    const t = now();
    const id = randomId();
    await c.env.DB.prepare('INSERT INTO users (id, phone, created_at, updated_at) VALUES (?,?,?,?)').bind(id, phone, t, t).run();
    user = (await c.env.DB.prepare('SELECT * FROM users WHERE id = ?').bind(id).first<User>())!;
  }
  if (!isNew) {
    const pin = await needsPin(c.env, user.id, device);
    if (pin) return json({ needPin: true, ticket: pin.ticket, resetAt: pin.resetAt });
  }
  const token = await createSession(c.env, user.id, 'otp', device);
  const pk = await c.env.DB.prepare('SELECT COUNT(*) AS n FROM passkeys WHERE user_id = ?').bind(user.id).first<{ n: number }>();
  return json({ token, isNew, hasPasskey: (pk?.n ?? 0) > 0, user: publicUser(user), ...(suggestedName && !user.name ? { suggestedName } : {}) });
}

/** Second step after the SMS code: the user's 6-digit PIN. */
async function pinVerify(c: Ctx) {
  const b = await readJson<{ ticket: string; pin: string }>(c.req);
  const { userId, device } = await checkPinTicket(c.env, String(b.ticket ?? ''), String(b.pin ?? ''), c.later);
  const user = (await c.env.DB.prepare('SELECT * FROM users WHERE id = ?').bind(userId).first<User>())!;
  const token = await createSession(c.env, user.id, 'otp', device);
  const pk = await c.env.DB.prepare('SELECT COUNT(*) AS n FROM passkeys WHERE user_id = ?').bind(user.id).first<{ n: number }>();
  return json({ token, isNew: false, hasPasskey: (pk?.n ?? 0) > 0, user: publicUser(user) });
}

// --------------------------------------------------------------- passkeys
function rp(c: Ctx) {
  const rpID = c.url.hostname;
  return { rpID, origins: [...androidOrigins(c.env), `https://${rpID}`] };
}

async function saveChallenge(env: Env, kind: 'register' | 'login', challenge: string, userId: string | null) {
  const id = randomId();
  await env.DB.prepare('DELETE FROM challenges WHERE expires_at < ?').bind(now()).run();
  await env.DB.prepare('INSERT INTO challenges (id, user_id, challenge, kind, expires_at) VALUES (?,?,?,?,?)')
    .bind(id, userId, challenge, kind, now() + CHALLENGE_TTL_MS)
    .run();
  return id;
}

async function takeChallenge(env: Env, id: string, kind: 'register' | 'login') {
  const row = await env.DB.prepare('SELECT * FROM challenges WHERE id = ? AND kind = ?')
    .bind(id, kind)
    .first<{ challenge: string; user_id: string | null; expires_at: number }>();
  await env.DB.prepare('DELETE FROM challenges WHERE id = ?').bind(id).run();
  if (!row || row.expires_at < now()) throw new HttpError(400, 'CHALLENGE_EXPIRED');
  return row;
}

async function passkeyRegisterOptions(c: Ctx) {
  const { user } = await requireUser(c);
  const { rpID } = rp(c);
  const existing = await c.env.DB.prepare('SELECT id, transports FROM passkeys WHERE user_id = ?')
    .bind(user.id)
    .all<{ id: string; transports: string }>();
  const options = await generateRegistrationOptions({
    rpName: c.env.RP_NAME,
    rpID,
    userID: new Uint8Array(new TextEncoder().encode(user.id)),
    userName: user.phone,
    userDisplayName: user.name || user.phone,
    attestationType: 'none',
    excludeCredentials: existing.results.map((p) => ({ id: p.id, transports: JSON.parse(p.transports) as AuthenticatorTransportFuture[] })),
    authenticatorSelection: { residentKey: 'required', requireResidentKey: true, userVerification: 'preferred', authenticatorAttachment: 'platform' },
  });
  const flowId = await saveChallenge(c.env, 'register', options.challenge, user.id);
  return json({ flowId, options });
}

async function passkeyRegisterVerify(c: Ctx) {
  const { user } = await requireUser(c);
  const body = await readJson<{ flowId: string; response: RegistrationResponseJSON; device?: string }>(c.req);
  const ch = await takeChallenge(c.env, body.flowId, 'register');
  if (ch.user_id !== user.id) throw new HttpError(400, 'CHALLENGE_MISMATCH');
  const { rpID, origins } = rp(c);
  let v;
  try {
    v = await verifyRegistrationResponse({
      response: body.response,
      expectedChallenge: ch.challenge,
      expectedOrigin: origins,
      expectedRPID: rpID,
      requireUserVerification: false,
    });
  } catch (e) {
    throw new HttpError(400, 'PASSKEY_INVALID', (e as Error).message);
  }
  if (!v.verified) throw new HttpError(400, 'PASSKEY_INVALID');
  const info = v.registrationInfo;
  const cred = info.credential;
  await c.env.DB.prepare(
    'INSERT OR REPLACE INTO passkeys (id, user_id, public_key, counter, transports, device, created_at, aaguid, device_type, backed_up) VALUES (?,?,?,?,?,?,?,?,?,?)',
  )
    .bind(
      cred.id,
      user.id,
      b64url(cred.publicKey),
      cred.counter,
      JSON.stringify(cred.transports ?? body.response?.response?.transports ?? []),
      (body.device ?? '').slice(0, 80),
      now(),
      info.aaguid ?? '',
      info.credentialDeviceType ?? '',
      info.credentialBackedUp ? 1 : 0,
    )
    .run();
  return json({ ok: true });
}

async function passkeyLoginOptions(c: Ctx) {
  const { rpID } = rp(c);
  // If the app sends the typed phone number, point the phone at that user's
  // exact passkeys (more reliable on some Android builds than discovery).
  let allow: { id: string; transports?: AuthenticatorTransportFuture[] }[] = [];
  const body = await c.req.json<{ countryCode?: string; number?: string }>().catch(() => ({}) as { countryCode?: string; number?: string });
  if (body.countryCode && body.number) {
    try {
      const phone = normalisePhone(body.countryCode, body.number);
      const rows = await c.env.DB.prepare('SELECT p.id, p.transports FROM passkeys p JOIN users u ON u.id = p.user_id WHERE u.phone = ?')
        .bind(phone)
        .all<{ id: string; transports: string }>();
      allow = rows.results.map((r) => ({ id: r.id, transports: JSON.parse(r.transports) as AuthenticatorTransportFuture[] }));
    } catch {
      allow = [];
    }
  }
  const options = await generateAuthenticationOptions({ rpID, userVerification: 'preferred', allowCredentials: allow });
  const flowId = await saveChallenge(c.env, 'login', options.challenge, null);
  return json({ flowId, options });
}

async function passkeyLoginVerify(c: Ctx) {
  const body = await readJson<{ flowId: string; response: AuthenticationResponseJSON; device?: string }>(c.req);
  const ch = await takeChallenge(c.env, body.flowId, 'login');
  const pk = await c.env.DB.prepare('SELECT * FROM passkeys WHERE id = ?')
    .bind(body.response?.id ?? '')
    .first<{ id: string; user_id: string; public_key: string; counter: number; transports: string }>();
  if (!pk) throw new HttpError(404, 'PASSKEY_NOT_FOUND', 'This passkey is no longer registered. Log in with OTP.');
  const { rpID, origins } = rp(c);
  let v;
  try {
    v = await verifyAuthenticationResponse({
      response: body.response,
      expectedChallenge: ch.challenge,
      expectedOrigin: origins,
      expectedRPID: rpID,
      requireUserVerification: false,
      credential: {
        id: pk.id,
        publicKey: fromB64url(pk.public_key),
        counter: pk.counter,
        transports: JSON.parse(pk.transports) as AuthenticatorTransportFuture[],
      },
    });
  } catch (e) {
    throw new HttpError(400, 'PASSKEY_INVALID', (e as Error).message);
  }
  if (!v.verified) throw new HttpError(400, 'PASSKEY_INVALID');
  await c.env.DB.prepare('UPDATE passkeys SET counter = ?, last_used_at = ? WHERE id = ?')
    .bind(v.authenticationInfo.newCounter, now(), pk.id)
    .run();
  const user = (await c.env.DB.prepare('SELECT * FROM users WHERE id = ?').bind(pk.user_id).first<User>())!;
  const token = await createSession(c.env, user.id, 'passkey', body.device ?? '');
  return json({ token, isNew: false, hasPasskey: true, user: publicUser(user) });
}

// --------------------------------------------------------------- fingerprint (device key) login
async function deviceKeyRegister(c: Ctx) {
  const { user } = await requireUser(c);
  const b = await readJson<{ publicKey: string; device?: string }>(c.req);
  let raw: Uint8Array;
  try {
    raw = fromB64url(String(b.publicKey ?? ''));
  } catch {
    throw new HttpError(400, 'INVALID_KEY');
  }
  if (raw.length !== 32) throw new HttpError(400, 'INVALID_KEY');
  const id = randomId();
  await c.env.DB.prepare('INSERT INTO device_keys (id, user_id, public_key, device, created_at) VALUES (?,?,?,?,?)')
    .bind(id, user.id, b64url(raw), (b.device ?? '').slice(0, 80), now())
    .run();
  return json({ keyId: id });
}

async function deviceKeyChallenge(c: Ctx) {
  const b = await readJson<{ keyId: string }>(c.req);
  const k = await c.env.DB.prepare('SELECT id FROM device_keys WHERE id = ?').bind(String(b.keyId ?? '')).first();
  if (!k) throw new HttpError(404, 'DEVICE_KEY_NOT_FOUND', 'Fingerprint login is not set up for this phone anymore. Log in with OTP.');
  const challenge = randomId(32);
  const flowId = await saveChallenge(c.env, 'login', challenge, `dk:${b.keyId}`);
  return json({ flowId, challenge });
}

async function deviceKeyVerify(c: Ctx) {
  const b = await readJson<{ flowId: string; keyId: string; signature: string; device?: string }>(c.req);
  const ch = await takeChallenge(c.env, String(b.flowId ?? ''), 'login');
  if (ch.user_id !== `dk:${b.keyId}`) throw new HttpError(400, 'CHALLENGE_MISMATCH');
  const k = await c.env.DB.prepare('SELECT * FROM device_keys WHERE id = ?')
    .bind(b.keyId)
    .first<{ id: string; user_id: string; public_key: string }>();
  if (!k) throw new HttpError(404, 'DEVICE_KEY_NOT_FOUND', 'Fingerprint login is not set up for this phone anymore. Log in with OTP.');
  let ok = false;
  try {
    const key = await crypto.subtle.importKey('raw', fromB64url(k.public_key), { name: 'Ed25519' }, false, ['verify']);
    ok = await crypto.subtle.verify({ name: 'Ed25519' }, key, fromB64url(String(b.signature ?? '')), new TextEncoder().encode(ch.challenge));
  } catch {
    ok = false;
  }
  if (!ok) throw new HttpError(401, 'BAD_SIGNATURE', 'Fingerprint login failed. Log in with OTP.');
  await c.env.DB.prepare('UPDATE device_keys SET last_used_at = ? WHERE id = ?').bind(now(), k.id).run();
  const user = (await c.env.DB.prepare('SELECT * FROM users WHERE id = ?').bind(k.user_id).first<User>())!;
  const token = await createSession(c.env, user.id, 'passkey', b.device ?? '');
  return json({ token, isNew: false, hasPasskey: true, user: publicUser(user) });
}

async function deviceKeyDelete(c: Ctx, id: string) {
  const { user } = await requireUser(c);
  await c.env.DB.prepare('DELETE FROM device_keys WHERE id = ? AND user_id = ?').bind(id, user.id).run();
  return json({ ok: true });
}

// --------------------------------------------------------------- profile & devices
async function me(c: Ctx) {
  const { user } = await requireUser(c);
  const pk = await c.env.DB.prepare('SELECT COUNT(*) AS n FROM passkeys WHERE user_id = ?').bind(user.id).first<{ n: number }>();
  return json({ user: publicUser(user), hasPasskey: (pk?.n ?? 0) > 0, role: await roleOf(c.env, user) });
}

async function updateMe(c: Ctx) {
  const { user, web } = await requireUser(c);
  const b = await readJson<{ name?: string; username?: string; about?: string }>(c.req);
  if (web) delete b.username; // that needs the phone
  const name = (b.name ?? user.name).trim().slice(0, 60);
  const about = (b.about ?? user.about).trim().slice(0, 140);
  let username = b.username === undefined ? user.username : b.username.trim().toLowerCase();
  if (username === '') username = null;
  if (username && !/^[a-z0-9._]{3,20}$/.test(username)) throw new HttpError(400, 'INVALID_USERNAME');
  if (username && username !== user.username) {
    const taken = await c.env.DB.prepare('SELECT 1 FROM users WHERE username = ? AND id != ?').bind(username, user.id).first();
    if (taken) throw new HttpError(409, 'USERNAME_TAKEN', 'This username is already taken');
  }
  await c.env.DB.prepare('UPDATE users SET name = ?, username = ?, about = ?, updated_at = ? WHERE id = ?')
    .bind(name, username, about, now(), user.id)
    .run();
  await profileChanged(c.env, user.id);
  return json({ user: publicUser({ ...user, name, username, about }) });
}

async function usernameAvailable(c: Ctx) {
  const u = (c.url.searchParams.get('u') ?? '').toLowerCase();
  if (!/^[a-z0-9._]{3,20}$/.test(u)) return json({ available: false, reason: 'INVALID' });
  const taken = await c.env.DB.prepare('SELECT 1 FROM users WHERE username = ?').bind(u).first();
  return json({ available: !taken });
}

async function listSessions(c: Ctx) {
  const { user, sessionId } = await requireUser(c);
  const rows = await c.env.DB.prepare('SELECT id, device, method, kind, spot, created_at, last_seen_at FROM sessions WHERE user_id = ? ORDER BY last_seen_at DESC')
    .bind(user.id)
    .all();
  return json({ sessions: rows.results.map((r) => ({ ...r, current: r.id === sessionId })) });
}

async function logout(c: Ctx) {
  const { user, sessionId, web } = await requireUser(c);
  if (web) {
    await c.env.DB.prepare('DELETE FROM sessions WHERE id = ?').bind(sessionId).run();
    await signOutSockets(c.env, user.id, { only: sessionId });
    await webEnded(c.env, user.id, sessionId);
    return json({ ok: true });
  }
  // Without its phone the browser has nobody to log it out again.
  await c.env.DB.prepare("DELETE FROM sessions WHERE id = ? OR (user_id = ? AND kind = 'web')").bind(sessionId, user.id).run();
  await c.env.DB.prepare('DELETE FROM push_tokens WHERE session_id = ?').bind(sessionId).run();
  await signOutSockets(c.env, user.id, {});
  return json({ ok: true });
}

async function revokeSession(c: Ctx, id: string) {
  const { user } = await requireUser(c);
  await c.env.DB.batch([
    c.env.DB.prepare('DELETE FROM push_tokens WHERE session_id = ? AND user_id = ?').bind(id, user.id),
    c.env.DB.prepare('DELETE FROM sessions WHERE id = ? AND user_id = ?').bind(id, user.id),
  ]);
  await signOutSockets(c.env, user.id, { only: id });
  c.later?.(wipeSync(c.env, user.id, id));
  return json({ ok: true });
}

async function resetPasskeys(c: Ctx) {
  const { user } = await requireUser(c);
  await c.env.DB.prepare('DELETE FROM passkeys WHERE user_id = ?').bind(user.id).run();
  return json({ ok: true });
}

async function deleteAccount(c: Ctx) {
  const { user } = await requireUser(c);
  await deleteUserStatuses(c.env, user.id);
  const groups = (await c.env.DB.prepare('SELECT group_id FROM group_members WHERE user_id = ?').bind(user.id).all<{ group_id: string }>()).results.map((x) => x.group_id);
  await c.env.DB.batch([
    c.env.DB.prepare('DELETE FROM sessions WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM passkeys WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM device_keys WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM user_keys WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM inbox WHERE to_user = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM push_tokens WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM user_contacts WHERE user_id = ? OR contact_id = ?').bind(user.id, user.id),
    c.env.DB.prepare('DELETE FROM group_members WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM identities WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM covers WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM identity_covers WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM dm_requests WHERE user_id = ? OR from_id = ?').bind(user.id, user.id),
    c.env.DB.prepare('DELETE FROM user_roles WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM two_step WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM identity_people WHERE user_id = ? OR person_id = ?').bind(user.id, user.id),
    c.env.DB.prepare('DELETE FROM blocks WHERE user_id = ? OR blocked_id = ?').bind(user.id, user.id),
    c.env.DB.prepare('DELETE FROM challenges WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM mutes WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM group_link_joins WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM group_removed WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM day_photos WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM day_profiles WHERE user_id = ?').bind(user.id),
    c.env.DB.prepare('DELETE FROM users WHERE id = ?').bind(user.id),
  ]);
  await signOutSockets(c.env, user.id, {});
  // Scheduled messages and reminders wait in the person's own hub.
  await c.env.HUB.get(c.env.HUB.idFromName(user.id)).fetch('https://hub/forget', { method: 'POST' });
  if (groups.length) {
    // A group whose only admin left: the oldest member takes over.
    await c.env.DB.prepare(
      `UPDATE group_members SET role = 'admin' WHERE (group_id, user_id) IN (
         SELECT g.value, (SELECT x.user_id FROM group_members x WHERE x.group_id = g.value ORDER BY x.added_at, x.rowid LIMIT 1) FROM json_each(?) g
          WHERE NOT EXISTS (SELECT 1 FROM group_members a WHERE a.group_id = g.value AND a.role = 'admin'))`,
    )
      .bind(JSON.stringify(groups))
      .run();
    c.later?.(Promise.all(groups.map((g) => groupEvent(c.env, g, { action: 'left', actor: user.id, targets: [user.id] }))));
  }
  return json({ ok: true });
}

// --------------------------------------------------------------- router
function assetLinks(env: Env) {
  const fingerprints = (env.ANDROID_CERT_SHA256 || '').split(',').map((s) => s.trim()).filter(Boolean);
  return json([
    {
      relation: ['delegate_permission/common.handle_all_urls', 'delegate_permission/common.get_login_creds'],
      target: { namespace: 'android_app', package_name: env.ANDROID_PACKAGE, sha256_cert_fingerprints: fingerprints },
    },
  ]);
}

async function route(c: Ctx): Promise<Response> {
  const { req, url } = c;
  const p = url.pathname.replace(/\/+$/, '') || '/';
  const m = req.method;
  if (m === 'GET' && p === '/.well-known/assetlinks.json') return assetLinks(c.env);
  if (m === 'GET' && p === '/') {
    // Asks the database too: "running" is no use if nothing can be read.
    await c.env.DB.prepare('SELECT COUNT(*) FROM (SELECT 1 FROM users LIMIT 1)').first();
    return json({ name: 'baatly-api', ok: true, version: c.env.VERSION?.id ?? '', maps: mapsConfigured(c.env), otp: otpBy(c.env), push: pushConfigured(c.env), media: mediaConfigured(c.env), rpId: url.hostname });
  }
  if (p.startsWith('/v1/auth/') || p === '/v1/web/link' || p === '/v1/username/available') {
    const ip = clientIp(c.req);
    if (ip && c.env.RL_AUTH && !(await c.env.RL_AUTH.limit({ key: ip })).success) throw new HttpError(429, 'SLOW_DOWN', 'Too many requests. Please wait a moment.');
  }
  if (m === 'GET' && p === '/v1/maps') {
    const { user } = await requireUser(c);
    return mapPass(c.env, c.url.origin, user.id);
  }
  if (m === 'GET' && p.startsWith('/v1/maps/')) {
    if (c.env.RL_MAPS && !(await c.env.RL_MAPS.limit({ key: p.split('/')[3].split('.')[0] })).success) throw new HttpError(429, 'SLOW_DOWN');
    return mapFile(c.env, c.url);
  }
  if (p.startsWith('/v1/admin/')) {
    const { user } = await requireUser(c);
    const r = await adminRoute(c, user, m, p);
    if (r) return r;
  }
  // The phone has the push, BAATLY itself may still be asleep: two ticks for the sender now. No login
  // needed: the proof came with that push and is good for this one message only.
  if (m === 'POST' && p === '/v1/delivered') {
    const b = await readJson<{ to: string; from: string; msgId: string; group?: string; dt: string }>(c.req);
    const [to, from, msgId, group] = [b.to, b.from, b.msgId, b.group ?? ''].map(String);
    const want = await deliveredKey(c.env, to, from, msgId, group);
    if (!want || b64url(want) !== String(b.dt ?? '')) throw new HttpError(403, 'WRONG_PROOF');
    await deliver(c.env, from, { type: 'receipt', from: to, msgIds: [msgId], status: 'delivered', ...(group ? { group } : {}) });
    // How long they waited for their two ticks, for our own statistics.
    c.later?.(
      c.env.DB.prepare("SELECT created_at FROM inbox WHERE to_user = ? AND json_extract(event, '$.msgId') = ? LIMIT 1").bind(to, msgId).first<{ created_at: number }>().then(
        (x) => x && record(c.env, c.later!, 'TICK two', now() - x.created_at, 200),
        () => {},
      ),
    );
    return json({ ok: true });
  }
  if (p === '/v1/web/link' || p === '/v1/web/claim') {
    const r = await webLinkRoute(c, m, p);
    if (r) return r;
  }
  if (p === '/v1/self' || p.startsWith('/v1/web/')) {
    const { user, web, sessionId } = await requireUser(c);
    const r = await webRoute(c, user, web, m, p, sessionId);
    if (r) return r;
  }
  if (m === 'POST' && p === '/v1/auth/otp/send') return otpSend(c);
  if (m === 'POST' && p === '/v1/auth/otp/verify') return otpVerify(c);
  if (m === 'POST' && p === '/v1/auth/truecaller') return truecallerLogin(c);
  if (m === 'POST' && p === '/v1/auth/pin') return pinVerify(c);
  if (m === 'POST' && p === '/v1/auth/pin/reset') return startPinReset(c.env, c);
  if (p === '/v1/me/two-step') {
    const { user } = await requireUser(c);
    return twoStepRoute(c, user.id, m);
  }
  if (p === '/v1/me/number' || p === '/v1/me/number/send') {
    const { user } = await requireUser(c);
    const r = await numberRoute(c, user, m, p, { start: otpStart, finish: otpFinish });
    if (r) return r;
  }
  if (m === 'POST' && p === '/v1/auth/passkey/register/options') return passkeyRegisterOptions(c);
  if (m === 'POST' && p === '/v1/auth/passkey/register/verify') return passkeyRegisterVerify(c);
  if (m === 'POST' && p === '/v1/auth/passkey/login/options') return passkeyLoginOptions(c);
  if (m === 'POST' && p === '/v1/auth/passkey/login/verify') return passkeyLoginVerify(c);
  if (m === 'POST' && p === '/v1/auth/logout') return logout(c);
  if (m === 'GET' && p === '/v1/me') return me(c);
  if (m === 'PATCH' && p === '/v1/me') return updateMe(c);
  if (m === 'DELETE' && p === '/v1/me') return deleteAccount(c);
  if (m === 'GET' && p === '/v1/username/available') return usernameAvailable(c);
  if (m === 'GET' && p === '/v1/me/sessions') return listSessions(c);
  if (m === 'DELETE' && p === '/v1/me/passkeys') return resetPasskeys(c);
  if (m === 'POST' && p === '/v1/auth/device/register') return deviceKeyRegister(c);
  if (m === 'POST' && p === '/v1/auth/device/challenge') return deviceKeyChallenge(c);
  if (m === 'POST' && p === '/v1/auth/device/verify') return deviceKeyVerify(c);
  const dk = p.match(/^\/v1\/me\/device-keys\/([\w-]+)$/);
  if (m === 'DELETE' && dk) return deviceKeyDelete(c, dk[1]);
  // Call link: opens BAATLY and calls the person who shared it.
  const cl = p.match(/^\/c\/([\w-]{6,64})$/);
  if (m === 'GET' && cl) {
    const v = c.url.searchParams.get('v') === '1' ? '1' : '0';
    const deep = `baatly://call/${cl[1]}?v=${v}`;
    const intent = `intent://call/${cl[1]}?v=${v}#Intent;scheme=baatly;package=app.baatly.baatly;S.browser_fallback_url=${encodeURIComponent('https://baatly-api.baatly.workers.dev/get')};end`;
    const html = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Join BAATLY ${v === '1' ? 'video' : 'voice'} call</title>
<style>body{margin:0;font-family:system-ui,sans-serif;background:#181210;color:#f3e9e4;display:flex;min-height:100vh;align-items:center;justify-content:center;text-align:center}
.b{display:inline-block;margin:10px;padding:14px 28px;border-radius:28px;background:#e06a4e;color:#fff;text-decoration:none;font-weight:700}.l{color:#bda;}</style></head>
<body><div><div style="font-size:54px">${v === '1' ? '🎥' : '📞'}</div><h2>Join ${v === '1' ? 'video' : 'voice'} call on BAATLY</h2>
<a class="b" href="${intent}">Join call</a><p style="opacity:.7">Don't have BAATLY? <a class="l" href="/get">Download</a></p></div>
<script>setTimeout(function(){location.href=${JSON.stringify(deep)}},300)</script></body></html>`;
    return new Response(html, { headers: { 'content-type': 'text/html; charset=utf-8' } });
  }
  // Profile link (from "QR code › Share"): opens the person's chat in BAATLY.
  const ul = p.match(/^\/u\/([\w-]{6,64})$/);
  if (m === 'GET' && ul) {
    const deep = `baatly://u/${ul[1]}`;
    const intent = `intent://u/${ul[1]}#Intent;scheme=baatly;package=app.baatly.baatly;S.browser_fallback_url=${encodeURIComponent('https://baatly-api.baatly.workers.dev/get')};end`;
    const html = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Chat on BAATLY</title>
<style>body{margin:0;font-family:system-ui,sans-serif;background:#181210;color:#f3e9e4;display:flex;min-height:100vh;align-items:center;justify-content:center;text-align:center}
.b{display:inline-block;margin:10px;padding:14px 28px;border-radius:28px;background:#e06a4e;color:#fff;text-decoration:none;font-weight:700}.l{color:#bda;}</style></head>
<body><div><div style="font-size:54px">💬</div><h2>Chat on BAATLY</h2>
<a class="b" href="${intent}">Open in BAATLY</a><p style="opacity:.7">Don't have BAATLY? <a class="l" href="/get">Download</a></p></div>
<script>setTimeout(function(){location.href=${JSON.stringify(deep)}},300)</script></body></html>`;
    return new Response(html, { headers: { 'content-type': 'text/html; charset=utf-8' } });
  }
  // Invite link of a group. Nothing about the group is shown here: only BAATLY asks for that, logged in.
  const jl = p.match(/^\/j\/([\w-]{8,64})$/);
  if (m === 'GET' && jl) {
    const deep = `baatly://j/${jl[1]}`;
    const intent = `intent://j/${jl[1]}#Intent;scheme=baatly;package=app.baatly.baatly;S.browser_fallback_url=${encodeURIComponent('https://baatly-api.baatly.workers.dev/get')};end`;
    const html = `<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Join a group on BAATLY</title>
<style>body{margin:0;font-family:system-ui,sans-serif;background:#181210;color:#f3e9e4;display:flex;min-height:100vh;align-items:center;justify-content:center;text-align:center}
.b{display:inline-block;margin:10px;padding:14px 28px;border-radius:28px;background:#e06a4e;color:#fff;text-decoration:none;font-weight:700}.l{color:#bda;}</style></head>
<body><div><div style="font-size:54px">💬</div><h2>Join a group on BAATLY</h2>
<a class="b" href="${intent}">Open group</a><p style="opacity:.7">Don't have BAATLY? <a class="l" href="/get">Download</a></p></div>
<script>setTimeout(function(){location.href=${JSON.stringify(deep)}},300)</script></body></html>`;
    return new Response(html, { headers: { 'content-type': 'text/html; charset=utf-8' } });
  }
  if (m === 'GET') {
    const html = publicPage(p);
    if (html) return html;
  }
  if (m === 'GET' && p === '/get') {
    return Response.redirect('https://github.com/aggarwal97kajal-lab/baatly/releases/latest/download/baatly.apk', 302);
  }
  if (/^\/v1\/(blocks|reports)(\/|$)/.test(p)) {
    const { user } = await requireUser(c);
    const r = await safetyRoute(c, user, m, p);
    if (r) return r;
  }
  if (p === '/v1/me/birthday' || p === '/v1/birthdays') {
    const { user } = await requireUser(c);
    const r = await birthdayRoute(c, user, m, p);
    if (r) return r;
  }
  if (p === '/v1/support') {
    const { user } = await requireUser(c);
    const r = await supportRoute(c, user, m, p);
    if (r) return r;
  }
  if (/^\/v1\/capsules(\/|$)/.test(p)) {
    const { user } = await requireUser(c);
    const r = await capsuleRoute(c, user, m, p);
    if (r) return r;
  }
  if (p === '/v1/gifs') {
    const { user } = await requireUser(c);
    const r = await gifRoute(c, user, m, p);
    if (r) return r;
  }
  if (/^\/v1\/communities(\/|$)/.test(p)) {
    const { user } = await requireUser(c);
    const r = await communityRoute(c, user, m, p);
    if (r) return r;
  }
  if (/^\/v1\/channels(\/|$)/.test(p)) {
    const { user } = await requireUser(c);
    const r = await channelRoute(c, user, m, p);
    if (r) return r;
  }
  if (p === '/v1/voice' || /^\/v1\/gcalls(\/|$)/.test(p)) {
    const { user, web, sessionId } = await requireUser(c);
    const r = await groupCallRoute(c, user, m, p, web ? sessionId : null);
    if (r) return r;
  }
  if (/^\/v1\/calls(\/|$)/.test(p)) {
    const { user, web, sessionId } = await requireUser(c);
    const r = await callRoute(c, user, m, p, web ? sessionId : null);
    if (r) return r;
  }
  if (/^\/v1\/me\/identities(\/|$)/.test(p)) {
    const { user } = await requireUser(c);
    const r = await identityRoute(c, user, m, p);
    if (r) return r;
  }
  const jn = p.match(/^\/v1\/join\/([\w-]{8,64})$/);
  if (jn) {
    const { user } = await requireUser(c);
    const r = await joinRoute(c, user, m, jn[1]);
    if (r) return r;
  }
  if (/^\/v1\/groups(\/|$)/.test(p)) {
    const { user } = await requireUser(c);
    const r = await groupRoute(c, user, m, p);
    if (r) return r;
  }
  if (/^\/v1\/media(\/|$)/.test(p)) {
    const { user } = await requireUser(c);
    const r = await mediaRoute(c, user, m, p);
    if (r) return r;
  }
  if (p === '/v1/me/day' || p.startsWith('/v1/me/day/')) {
    const { user } = await requireUser(c);
    const r = await dayRoute(c, user, m, p);
    if (r) return r;
  }
  if (/^\/v1\/status(\/|$)/.test(p)) {
    const { user } = await requireUser(c);
    const r = await statusRoute(c, user, m, p);
    if (r) return r;
  }
  if (/^\/v1\/(keys|contacts|users|messages|receipts|typing|inbox|ws|push|scheduled|reminders|share)(\/|$)/.test(p) || /^\/v1\/(me\/(photo|photo\/live|cover|privacy)|mutes)$/.test(p)) {
    const { user, sessionId, web } = await requireUser(c);
    const r = await chatRoute(c, user, m, p, sessionId, web);
    if (r) return r;
  }
  const s = p.match(/^\/v1\/me\/sessions\/([\w-]+)$/);
  if (m === 'DELETE' && s) return revokeSession(c, s[1]);
  throw new HttpError(404, 'NOT_FOUND');
}

export { UserHub } from './hub';

/** Call and profile links are web pages: only our own script may run, and nobody can frame them. */
async function secureHtml(r: Response): Promise<Response> {
  const nonce = randomId();
  const html = (await r.text()).replaceAll('<script>', `<script nonce="${nonce}">`);
  const h = new Headers(r.headers);
  h.set('content-security-policy', `default-src 'none'; style-src 'unsafe-inline'; script-src 'nonce-${nonce}'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`);
  h.set('referrer-policy', 'no-referrer');
  return new Response(html, { status: r.status, headers: h });
}

export default {
  async scheduled(ev: ScheduledController, env: Env): Promise<void> {
    if (env.MAINTENANCE) return;
    await logCtx.run({ rid: `cron-${randomId(6)}`, route: 'cron' }, async () => {
      const jobs: [string, () => Promise<unknown>][] = [
        ['statuses', () => expireStatuses(env)],
        ['media', () => expireMedia(env)],
        ['browsers', () => expireWeb(env)],
        ['rate limits', () => cleanupRateLimits(env)],
        // 2:30 at night in India.
        ['old rows', async () => void (new Date(ev.scheduledTime).getUTCHours() === 21 && (await cleanOld(env)))],
        [
          'health',
          async () => {
            const bad = await checkHealth(env);
            if (!bad) return;
            log.error('health alert', { alert: bad });
            // One e-mail in 6 hours is enough.
            const quiet = await limit(env, 'alert', 'health', 1, 6 * 3600).then(() => false, () => true);
            if (!quiet) await mail(env, `[BAATLY alert] ${bad}`, `<p>${bad}</p><p>Open BAATLY › Settings › Admin to see which requests.</p>`);
          },
        ],
      ];
      // One failing job must not stop the others.
      for (const [job, run] of jobs) await run().catch((err) => log.error('cron job failed', { job, err }));
    });
  },

  async fetch(req: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    const url = new URL(req.url);
    if (env.MAINTENANCE) return json({ error: 'MAINTENANCE', message: 'BAATLY is being updated. Please try again in a few minutes.' }, 503);
    const start = Date.now();
    const rid = (req.headers.get('cf-ray') ?? randomId(8)).slice(0, 40);
    let name = routeOf(req.method, url.pathname);
    return logCtx.run({ rid, route: name }, async () => {
      const later = (p: Promise<unknown>) => ctx.waitUntil(p.catch((err) => log.error('background work failed', { err })));
      let r: Response;
      let code: string | undefined;
      try {
        r = await route({ req, env, url, later });
      } catch (e) {
        if (e instanceof HttpError) {
          code = e.code;
          r = json({ error: e.code, message: e.message }, e.status);
        } else {
          code = 'SERVER_ERROR';
          log.error('request crashed', { err: e });
          r = json({ error: 'SERVER_ERROR', message: 'Something went wrong. Please try again.', rid }, 500);
        }
      }
      const status = r.status;
      if (status === 101) return r; // a WebSocket: open for hours, not a request to time
      const ms = Date.now() - start;
      if (code === 'NOT_FOUND') name = 'unknown'; // made-up addresses must not fill the numbers
      log[status >= 500 ? 'error' : status === 429 || ms > 2000 ? 'warn' : 'info']('request', { method: req.method, route: name, status, ms, ...(code ? { code } : {}) });
      record(env, later, name, ms, status);
      if ((r.headers.get('content-type') ?? '').startsWith('text/html')) r = await secureHtml(r);
      const h = new Headers(r.headers);
      h.set('x-request-id', rid);
      h.set('x-content-type-options', 'nosniff');
      h.set('strict-transport-security', 'max-age=31536000');
      return new Response(r.body, { status, headers: h });
    });
  },
};
