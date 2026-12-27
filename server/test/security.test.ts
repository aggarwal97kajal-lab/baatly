import { beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { B, call, login, sql, wait, type User } from './helpers';
import { OLA_KEY } from './server';
import { TEST_LOGIN_ENDS, testCode } from '../src/otp';

let owner: User, mod: User, user: User;
const freshCodes = () => sql('DELETE FROM otp_requests');

beforeAll(async () => {
  owner = await login('9800000001', 'Owner');
  mod = await login('9800000002', 'Mod');
  user = await login('9800000003', 'User');
});
beforeEach(() => void freshCodes());

describe('login', () => {
  it('needs a valid token, and logging out ends it', async () => {
    expect((await call('GET', '/v1/me')).status).toBe(401);
    expect((await call('GET', '/v1/me', undefined, { token: 'x' })).status).toBe(401);
    const u = await login('9800000004');
    expect((await call('GET', '/v1/me', undefined, u)).status).toBe(200);
    await call('POST', '/v1/auth/logout', {}, u);
    expect((await call('GET', '/v1/me', undefined, u)).status).toBe(401);
  });

  it("the owner's fixed code works for that phone only, few times a day, and not for long", async () => {
    const send = (number: string) => call('POST', '/v1/auth/otp/send', { countryCode: '+91', number });
    const verify = (requestId: string, code: string) => call('POST', '/v1/auth/otp/verify', { requestId, code });
    const mine = await send('9800000077'), other = await send('9800000076');
    expect((await verify(mine.requestId, '123456')).error).toBe('WRONG_OTP');
    expect((await verify(other.requestId, '482913')).error).toBe('WRONG_OTP');
    expect((await verify(mine.requestId, '482913')).token).toBeTruthy();
    sql("UPDATE otp_requests SET created_at = created_at - 3600000 WHERE phone = '+919800000077'");
    sql(`INSERT INTO otp_requests (id, phone, provider_ref, created_at) VALUES ${Array.from({ length: 9 }, (_, i) => `('old${i}', '+919800000077', 'test', ${Date.now() - 7200_000})`).join(',')}`);
    expect((await send('9800000077')).status).toBe(429);
    const env = { TEST_LOGIN: '+919800000077=482913, +919800000078=123456,+919800000079=777777' } as never;
    expect(testCode(env, '+919800000077', TEST_LOGIN_ENDS - 1)).toBe('482913');
    expect(testCode(env, '+919800000077', TEST_LOGIN_ENDS)).toBeNull();
    // Codes anyone would try first are not accepted.
    expect([testCode(env, '+919800000078', 0), testCode(env, '+919800000079', 0), testCode({} as never, '+919800000077', 0)]).toEqual([null, null, null]);
  });

  it('allows 5 guesses of a code, also when they come all at once', async () => {
    const o = await call('POST', '/v1/auth/otp/send', { countryCode: '+91', number: '9800000005' });
    const r = await Promise.all(Array.from({ length: 15 }, (_, i) => call('POST', '/v1/auth/otp/verify', { requestId: o.requestId, code: `11111${i % 10}` })));
    expect(r.filter((x) => x.error === 'WRONG_OTP').length).toBeLessThanOrEqual(5);
    expect((await call('POST', '/v1/auth/otp/verify', { requestId: o.requestId, code: '123456' })).status).toBe(429);
  });

  it('sets no cookies: a login travels only in the Authorization header', async () => {
    const o = await call('POST', '/v1/auth/otp/send', { countryCode: '+91', number: '9800000006' });
    const v = await call('POST', '/v1/auth/otp/verify', { requestId: o.requestId, code: '123456' });
    expect(v.token).toBeTruthy();
    expect(v.headers.get('set-cookie')).toBeNull();
    const r = await fetch(`${B}/v1/me`, { headers: { cookie: `token=${v.token}; session=${v.token}` } });
    expect(r.status).toBe(401);
  });
});

describe('PIN', () => {
  const ticket = async (number: string) => {
    freshCodes();
    const o = await call('POST', '/v1/auth/otp/send', { countryCode: '+91', number });
    return (await call('POST', '/v1/auth/otp/verify', { requestId: o.requestId, code: '123456' })).ticket as string;
  };
  const stored = (id: string) => sql<{ hash: string; fails: number }>(`SELECT hash, fails FROM two_step WHERE user_id = '${id}'`)[0];

  it('is stored as Argon2id, and works', async () => {
    const u = await login('9800000011');
    await call('PUT', '/v1/me/two-step', { pin: '246810' }, u);
    await wait(1500);
    expect(stored(u.id).hash).toMatch(/^a2p\$/);
    const t = await ticket(u.number);
    expect((await call('POST', '/v1/auth/pin', { ticket: t, pin: '111111' })).error).toBe('WRONG_PIN');
    expect((await call('POST', '/v1/auth/pin', { ticket: t, pin: '246810' })).token).toBeTruthy();
    expect(stored(u.id).fails).toBe(0);
  });

  it('set before the change still works, and is upgraded', async () => {
    const u = await login('9800000012');
    const salt = 'old-salt-old-salt';
    const key = await crypto.subtle.importKey('raw', new TextEncoder().encode('135790'), 'PBKDF2', false, ['deriveBits']);
    const old = Buffer.from(await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt: new TextEncoder().encode(salt), iterations: 100_000 }, key, 256)).toString('base64');
    sql(`INSERT INTO two_step (user_id, hash, salt) VALUES ('${u.id}', '${old}', '${salt}')`);
    expect((await call('POST', '/v1/auth/pin', { ticket: await ticket(u.number), pin: '135790' })).token).toBeTruthy();
    await wait(1500);
    expect(stored(u.id).hash).toMatch(/^a2p\$/);
    expect((await call('POST', '/v1/auth/pin', { ticket: await ticket(u.number), pin: '135790' })).token).toBeTruthy();
  });

  it('locks after 5 wrong ones, also when they come all at once', async () => {
    const u = await login('9800000013');
    await call('PUT', '/v1/me/two-step', { pin: '999999' }, u);
    await wait(1500);
    const t = await ticket(u.number);
    let wrong = 0;
    for (let i = 0; i < 4; i++) {
      const r = await Promise.all(Array.from({ length: 8 }, (_, k) => call('POST', '/v1/auth/pin', { ticket: t, pin: `1${i}${k}000` })));
      wrong += r.filter((x) => x.error === 'WRONG_PIN').length;
    }
    expect(wrong).toBeLessThanOrEqual(5);
    for (let i = 0; i < 5; i++) await call('POST', '/v1/auth/pin', { ticket: t, pin: '000000' });
    expect((await call('POST', '/v1/auth/pin', { ticket: t, pin: '999999' })).error).toBe('PIN_LOCKED');
  });
});

describe('roles', () => {
  const role = (r: string, by: User) => call('PUT', '/v1/admin/roles', { number: mod.number, role: r }, by);

  it('gives each role only its own permissions', async () => {
    await call('POST', '/v1/reports', { user: mod.id, reason: 'spam', evidence: ['hello'] }, user);
    for (const p of ['/v1/admin/reports', '/v1/admin/metrics', '/v1/admin/roles']) {
      expect((await call('GET', p)).status).toBe(401);
      expect((await call('GET', p, undefined, user)).status).toBe(403);
      expect((await call('GET', p, undefined, owner)).status).toBe(200);
    }
    expect((await role('admin', mod)).status).toBe(403); // nobody promotes themselves
    expect((await role('moderator', owner)).status).toBe(200);
    expect((await call('GET', '/v1/me', undefined, mod)).role).toBe('moderator');
    const r = await call('GET', '/v1/admin/reports', undefined, mod);
    expect(r.reports).toHaveLength(1);
    expect((await call('GET', '/v1/admin/metrics', undefined, mod)).status).toBe(403);
    expect((await role('admin', mod)).status).toBe(403);
    expect((await call('POST', `/v1/admin/reports/${r.reports[0].id}/resolve`, {}, mod)).status).toBe(200);
    expect((await call('GET', '/v1/admin/reports', undefined, mod)).reports).toHaveLength(0);
  });

  it('takes effect at once when removed, leaves a record, and owners stay', async () => {
    await role('user', owner);
    expect((await call('GET', '/v1/admin/reports', undefined, mod)).status).toBe(403);
    expect((await role('god', owner)).status).toBe(400);
    expect((await call('PUT', '/v1/admin/roles', { number: owner.number, role: 'user' }, owner)).error).toBe('OWNER');
    const done = sql<{ action: string }>('SELECT action FROM admin_audit').map((x) => x.action);
    expect(done).toEqual(expect.arrayContaining(['role.moderator', 'reports.resolve', 'role.user']));
  });

  it('keeps group settings to group admins', async () => {
    const g = (await call('POST', '/v1/groups', { name: 'Team', members: [user.id] }, owner)).group;
    expect((await call('PATCH', `/v1/groups/${g.id}/settings`, { sendMessages: 'admins' }, user)).status).toBe(403);
    expect((await call('DELETE', `/v1/groups/${g.id}/members/${owner.id}`, undefined, user)).status).toBe(403);
    expect((await call('GET', `/v1/groups/${g.id}`, undefined, mod)).status).toBe(404);
  });
});

describe('SQL injection', () => {
  const evil = ["' OR '1'='1", "x'; DROP TABLE users; --", '" OR 1=1 --', "%' UNION SELECT token_hash FROM sessions --"];

  it('is only ever text', async () => {
    const before = sql<{ n: number }>('SELECT COUNT(*) AS n FROM users')[0].n;
    for (const x of evil) {
      const e = encodeURIComponent(x);
      expect((await call('PATCH', '/v1/me', { name: x, about: x }, user)).user.name).toBe(x);
      expect((await call('GET', `/v1/username/available?u=${e}`)).available).toBe(false);
      expect((await call('GET', `/v1/channels?q=${e}`, undefined, user)).text).not.toMatch(/token_hash/);
      expect((await call('GET', `/v1/users/${e}`, undefined, user)).status).toBe(404);
      expect((await call('POST', '/v1/auth/otp/verify', { requestId: x, code: '123456' })).status).toBe(400);
      expect((await call('POST', '/v1/auth/pin', { ticket: x, pin: x })).status).toBe(400);
      expect((await call('POST', '/v1/messages', { to: x, msgId: x, body: x }, user)).status).toBe(404);
      expect((await call('POST', '/v1/messages/recall', { msgId: x, to: [x], media: [x], capsule: x }, user)).status).toBe(200);
    }
    expect(sql<{ n: number }>('SELECT COUNT(*) AS n FROM users')[0].n).toBe(before);
  });

  it('has no query in the code built from anything but ? marks', async () => {
    const { readdirSync, readFileSync } = await import('node:fs');
    // Inside a query only these may be filled in: lists of "?".
    const fine = /^(\w+\.map\(\(\) => '\?'\)\.join\(','\)|marks|q)$/;
    for (const f of readdirSync('src').filter((x) => x.endsWith('.ts'))) {
      const code = readFileSync(`src/${f}`, 'utf8');
      for (const m of code.matchAll(/`[^`]*\b(SELECT|INSERT|UPDATE|DELETE)\b[^`]*`/g)) {
        for (const x of m[0].matchAll(/\$\{([^}]*)\}/g)) if (/\bFROM\b|\bINTO\b|\bSET\b/.test(m[0])) expect(x[1], f).toMatch(fine);
      }
    }
  });
});

describe('limits and keys', () => {
  it('slows down someone who asks too often', async () => {
    const r = [];
    for (let i = 0; i < 6; i++) r.push((await call('POST', '/v1/auth/otp/send', { countryCode: '+91', number: '9800000021' })).status);
    expect(r.slice(0, 3)).toEqual([200, 200, 200]);
    expect(r.slice(3)).toEqual([429, 429, 429]);
// This hour and the next: the test may run just as the hour changes.
    const hour = Math.floor(Date.now() / 3600_000);
    sql(`INSERT INTO rate_limits (k, n, expires) VALUES ${[hour, hour + 1].map((h) => `('contacts:${user.id}:${h}', 120, 9999999999999)`).join(', ')} ON CONFLICT(k) DO UPDATE SET n = 120`);
    expect((await call('POST', '/v1/contacts/match', { numbers: [] }, user)).status).toBe(429);
  });

  it('never shows the map key, and the map link opens nothing else', async () => {
    expect((await call('GET', '/v1/maps')).status).toBe(401);
    const { style } = await call('GET', '/v1/maps', undefined, user);
    const path = new URL(style).pathname;
    const s = await call('GET', path);
    expect(s.status).toBe(200);
    expect(s.text).not.toContain(OLA_KEY);
    expect(s.text).not.toContain('api_key');
    expect(s.text).not.toContain(':8798');
    const tile = await call('GET', path.replace(/styles\/.*/, 'data/1/2/3.pbf'));
    expect(tile.text).toBe('tile');
    const bad = path.replace(/\.(\d+)\./, (_, t) => `.${Number(t) + 1}.`);
    expect((await call('GET', bad)).status).toBe(403);
    expect((await call('GET', path.replace('tiles/vector/', 'tiles/vector/%2e%2e/%2e%2e/places/'))).status).toBe(404);
  });

  it('protects its web pages', async () => {
    const r = await call('GET', '/u/abcdefgh');
    const csp = r.headers.get('content-security-policy')!;
    expect(csp).toContain("frame-ancestors 'none'");
    expect(r.text).toContain(`nonce="${csp.match(/nonce-([^']+)/)![1]}"`);
    expect(r.headers.get('x-content-type-options')).toBe('nosniff');
    expect(r.headers.get('strict-transport-security')).toBeTruthy();
  });
});
