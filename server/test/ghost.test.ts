import { beforeAll, describe, expect, it } from 'vitest';
import { call, login, sql, wait, type User } from './helpers';

let a: User, b: User, c: User;
beforeAll(async () => {
  sql('DELETE FROM otp_requests');
  [a, b, c] = [await login('9813000001'), await login('9813000002'), await login('9813000003')];
  sql('DELETE FROM otp_requests');
});
const got = (u: User) => call('GET', '/v1/inbox', undefined, u).then((r) => r.events.filter((e: { type: string }) => e.type === 'msg').map((e: { msgId: string }) => e.msgId));
const socket = async (u: User, heard: string[] = []) => {
  const w = new WebSocket('ws://127.0.0.1:8799/v1/ws', { headers: { authorization: `Bearer ${u.token}` } } as never);
  w.onmessage = (e) => heard.push(String(e.data));
  await new Promise((r, x) => ((w.onopen = r), (w.onerror = x)));
  return w;
};

describe('send when online', () => {
  const plan = (id: string, to: User, u = a) => call('POST', '/v1/scheduled', { id, when: 'online', to: to.id, path: '/v1/messages', body: { to: to.id, msgId: id, body: 'x' }, chat: 'k' }, u);
  it('waits until they open BAATLY, can be taken back, and tells the sender', async () => {
    expect((await plan('wo-one', b)).status).toBe(200);
    expect((await plan('wo-two', b)).status).toBe(200);
    expect((await plan('wo-three', b)).status).toBe(200);
    await call('DELETE', '/v1/scheduled/wo-two', undefined, a);
    await wait(500);
    expect(await got(b)).toEqual([]);
    expect((await call('GET', '/v1/scheduled', undefined, a)).items.map((x: { id: string }) => x.id).sort()).toEqual(['wo-one', 'wo-three']);
    const heard: string[] = [];
    const wa = await socket(a, heard), wb = await socket(b);
    await wait(1500);
    expect((await got(b)).sort()).toEqual(['wo-one', 'wo-three']);
    expect(heard.filter((x) => x.includes('sched_sent')).length).toBe(2);
    expect((await call('GET', '/v1/scheduled', undefined, a)).items).toEqual([]);
    // Online right now: it goes at once.
    await plan('wo-now', b);
    await wait(800);
    expect(await got(b)).toContain('wo-now');
    wb.close();
    wa.close();
  });

  it("isn't possible with someone who hides when they are online", async () => {
    expect((await call('GET', `/v1/users/${c.id}/presence`, undefined, a)).hidden).toBeUndefined();
    await call('PUT', '/v1/me/privacy', { privacy: { lastSeen: { m: 3 }, online: 1 } }, c);
    expect((await call('GET', `/v1/users/${c.id}/presence`, undefined, a)).hidden).toBe(true);
    expect((await plan('wo-hid', c)).error).toBe('HIDDEN');
    // Last seen hidden, "online" still shown to everyone: also not.
    await call('PUT', '/v1/me/privacy', { privacy: { lastSeen: { m: 3 }, online: 0 } }, c);
    expect((await plan('wo-hid2', c)).error).toBe('HIDDEN');
    expect((await plan('wo-nobody', { ...c, id: 'nobody' })).error).toBe('USER_NOT_FOUND');
  });
});

describe('slow mode', () => {
  it('makes members wait, not admins, and cannot be passed off as something else', async () => {
    const gid = (await call('POST', '/v1/groups', { name: 'S', members: [b.id, c.id] }, a)).group.id;
    const say = (id: string, u: User, extra = {}) => call('POST', `/v1/groups/${gid}/messages`, { msgId: id, bodies: { [a.id]: 'x', [b.id]: 'x', [c.id]: 'x' }, ...extra }, u);
    expect((await call('PATCH', `/v1/groups/${gid}/settings`, { slow: 30 }, b)).error).toBe('ADMIN_ONLY');
    expect((await call('PATCH', `/v1/groups/${gid}/settings`, { slow: 7 }, a)).group.slow).toBe(0);
    expect((await call('PATCH', `/v1/groups/${gid}/settings`, { slow: 30 }, a)).group.slow).toBe(30);
    expect((await say('sl-1', b)).status).toBe(200);
    expect((await say('sl-1', b)).status).toBe(200); // the same one once more, for a new key
    expect((await say('sl-2', b)).error).toBe('SLOW_MODE');
    expect((await say('sl-3', c)).status).toBe(200); // everyone has their own wait
    expect([(await say('sl-4', a)).status, (await say('sl-5', a)).status]).toEqual([200, 200]);
    expect((await say('sl-6', b, { control: true, silent: true })).status).toBe(200);
    const ev = (await call('GET', '/v1/inbox', undefined, a)).events.find((e: { msgId?: string }) => e.msgId === 'sl-6');
    expect(ev.ctl).toBe(true); // phones show nothing of it unless it is a vote, a tick...
    sql(`UPDATE group_members SET last_msg_at = last_msg_at - 30000 WHERE group_id = '${gid}'`);
    expect((await say('sl-7', b)).status).toBe(200);
  });
});

describe('undo time', () => {
  it('sends after so many ms, whatever the clock of the phone says, unless it is taken back', async () => {
    const hold = (id: string, after: number) => call('POST', '/v1/scheduled', { id, after, path: '/v1/messages', body: { to: b.id, msgId: id, body: 'x' }, chat: 'k' }, a);
    const heard: string[] = [];
    const wa = await socket(a, heard);
    await hold('un-go', 1500);
    await hold('un-back', 1500);
    expect((await call('DELETE', '/v1/scheduled/un-back', undefined, a)).existed).toBe(true);
    expect(await got(b)).not.toContain('un-go');
    await wait(3000);
    const there = await got(b);
    expect([there.includes('un-go'), there.includes('un-back')]).toEqual([true, false]);
    expect(heard.some((x) => x.includes('sched_sent') && x.includes('un-go'))).toBe(true);
    expect((await call('DELETE', '/v1/scheduled/un-go', undefined, a)).existed).toBe(false);
    wa.close();
  });
});
