import { describe, expect, it } from 'vitest';
import { call, login } from './helpers';

const v = 'v'.repeat(43);
let n = 0;
const go = (who: string, codeVerifier = v) => call('POST', '/v1/auth/truecaller', { code: `code-${who}.${++n}`, codeVerifier, device: 'tc' });

describe('Continue with Truecaller', () => {
  it('makes an account with the number and name Truecaller gives', async () => {
    const a = await go('919811100001.IN.yes');
    expect(a.status).toBe(200);
    expect(a.isNew).toBe(true);
    expect(a.user.phone).toBe('+919811100001');
    expect(a.suggestedName).toBe('Riya Kapoor');
    expect((await call('GET', '/v1/me', undefined, a)).status).toBe(200);
  });

  it('opens the same account as the SMS code, and keeps its name', async () => {
    const u = await login('9811100002', 'Old Name');
    const a = await go('919811100002.IN.yes');
    expect(a.user.id).toBe(u.id);
    expect(a.isNew).toBe(false);
    expect(a.user.name).toBe('Old Name');
    expect(a.suggestedName).toBeUndefined();
  });

  it('still asks for the PIN', async () => {
    const u = await login('9811100003');
    expect((await call('PUT', '/v1/me/two-step', { pin: '730164' }, u)).status).toBe(200);
    const a = await go('919811100003.IN.yes');
    expect(a.needPin).toBe(true);
    expect(a.token).toBeUndefined();
  });

  it('uses each code once, and only with its own secret', async () => {
    const body = { code: 'code-919811100004.IN.yes.once', codeVerifier: v, device: 'tc' };
    expect((await call('POST', '/v1/auth/truecaller', body)).status).toBe(200);
    expect((await call('POST', '/v1/auth/truecaller', body)).status).toBe(400);
    expect((await go('919811100004.IN.yes', 'w'.repeat(43))).status).toBe(400);
  });

  it('refuses numbers it cannot be sure of', async () => {
    for (const who of ['919811100005.IN.no', '9811100005.IN.yes', '919811100005.FR.yes', '919811100005..yes', '.IN.yes', '4155550123.US.yes']) {
      const r = await go(who);
      expect([who, r.status, r.token]).toEqual([who, 400, undefined]);
    }
    expect((await call('POST', '/v1/auth/truecaller', { phone: '+919811100002' })).status).toBe(400);
    expect((await go('down')).status).toBe(502);
  });
});
