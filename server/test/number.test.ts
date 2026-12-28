import { describe, expect, it } from 'vitest';
import { call, login, sql, User, wait } from './helpers';

const free = () => sql('DELETE FROM otp_requests');
const events = async (u: User) => ((await call('GET', '/v1/inbox', undefined, u)).events ?? []) as Record<string, unknown>[];
const send = (u: User, number: string, pin?: string) => call('POST', '/v1/me/number/send', { countryCode: '+91', number, ...(pin ? { pin } : {}) }, u);

describe('change number', () => {
  it('keeps the account, tells who I chose, and shows the number only to who may see it', async () => {
    free();
    const [a, saved, stranger, quiet] = [await login('9833300001', 'Suraj'), await login('9833300002'), await login('9833300003'), await login('9833300004')];
    free();
    await call('POST', '/v1/contacts/match', { numbers: ['+919833300001'] }, saved);
    const g = (await call('POST', '/v1/groups', { name: 'Team', members: [saved.id] }, a)).group;
    await call('POST', '/v1/channels', { name: 'My shop', description: '' }, a);

    const s = await send(a, '9833300009');
    expect(s.status).toBe(200);
    // This code is for changing the number only: nobody gets a login out of it.
    expect((await call('POST', '/v1/auth/otp/verify', { requestId: s.requestId, code: '123456' })).status).toBe(400);
    expect((await call('POST', '/v1/me/number', { requestId: s.requestId, code: '123456' }, stranger)).status).toBe(400);
    expect((await call('POST', '/v1/me/number', { requestId: s.requestId, code: '000000' }, a)).status).toBe(400);
    const r = await call('POST', '/v1/me/number', { requestId: s.requestId, code: '123456', tell: [saved.id, stranger.id] }, a);
    expect([r.status, r.phone]).toEqual([200, '+919833300009']);
    await wait(800);

    // The same login goes on, as the same person.
    const me = await call('GET', '/v1/me', undefined, a);
    expect([me.user.id, me.user.phone, me.user.name]).toEqual([a.id, '+919833300009', 'Suraj']);
    expect((await call('GET', '/v1/groups', undefined, a)).groups.map((x: { id: string }) => x.id)).toContain(g.id);
    const num = async (u: User) => (await events(u)).filter((e) => e.type === 'number').map((e) => [e.user, e.phone]);
    expect(await num(saved)).toEqual([[a.id, '+919833300009']]);
    expect(await num(stranger)).toEqual([[a.id, '']]);
    expect(await num(quiet)).toEqual([]);
    expect((await events(saved)).some((e) => e.type === 'group' && e.action === 'number' && e.actor === a.id)).toBe(true);

    // The new number logs in to it; the old one is a new, empty account.
    free();
    expect((await login('9833300009', 'Suraj')).id).toBe(a.id);
    expect((await login('9833300001', 'Someone else')).id).not.toBe(a.id);
  });

  it('refuses a number that has an account, my own, and too many tries', async () => {
    free();
    const [a, b] = [await login('9833300011'), await login('9833300012')];
    free();
    const taken = await send(a, b.number);
    expect([taken.status, taken.error]).toEqual([409, 'NUMBER_TAKEN']);
    expect((await send(a, a.number)).error).toBe('SAME_NUMBER');
    // Taken between asking for the code and typing it.
    const s = await send(a, '9833300019');
    sql("UPDATE users SET phone = '+919833300019' WHERE id = '" + b.id + "'");
    expect((await call('POST', '/v1/me/number', { requestId: s.requestId, code: '123456' }, a)).status).toBeGreaterThanOrEqual(400);
    expect((await call('GET', '/v1/me', undefined, a)).user.phone).toBe('+919833300011');
    let last = 200;
    for (let i = 0; i < 7; i++) last = (await send(a, b.number)).status;
    expect(last).toBe(429);
  });

  it('asks for the PIN first', async () => {
    free();
    const a = await login('9833300021');
    await call('PUT', '/v1/me/two-step', { pin: '482915' }, a);
    expect((await send(a, '9833300029')).error).toBe('NEED_PIN');
    expect((await send(a, '9833300029', '111111')).error).toBe('WRONG_PIN');
    expect((await send(a, '9833300029', '482915')).status).toBe(200);
    free();
  });
});
