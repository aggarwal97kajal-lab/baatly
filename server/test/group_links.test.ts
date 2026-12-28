import { beforeAll, describe, expect, it } from 'vitest';
import { call, login, sql, wait, type User } from './helpers';

let a: User, b: User, c: User, d: User, gid: string;
beforeAll(async () => {
  sql('DELETE FROM otp_requests');
  [a, b, c, d] = [await login('9814000001'), await login('9814000002'), await login('9814000003'), await login('9814000004')];
  sql('DELETE FROM otp_requests');
  gid = (await call('POST', '/v1/groups', { name: 'L', members: [b.id] }, a)).group.id;
});
const make = async (o = {}, u = a) => (await call('POST', `/v1/groups/${gid}/links`, o, u)).links[0].code as string;
const join = (code: string, u: User) => call('POST', `/v1/join/${code}`, {}, u);
const leave = (u: User) => call('DELETE', `/v1/groups/${gid}/members/${u.id}`, undefined, u);

describe('invite links', () => {
  it('are made by admins only and show the group before joining', async () => {
    expect((await call('POST', `/v1/groups/${gid}/links`, {}, b)).error).toBe('ADMIN_ONLY');
    expect((await call('GET', `/v1/groups/${gid}/links`, undefined, b)).error).toBe('ADMIN_ONLY');
    const code = await make();
    const g = (await call('GET', `/v1/join/${code}`, undefined, c)).group;
    expect([g.name, g.members, g.joined]).toEqual(['L', 2, false]);
    const page = await fetch(`http://127.0.0.1:8799/j/${code}`).then((r) => r.text());
    expect(page).toContain(`baatly://j/${code}`);
    expect((await join('nosuchlink99', c)).error).toBe('LINK_OVER');
  });

  it('let in as many as allowed, even when they come at once', async () => {
    const code = await make({ max: 1 });
    const r = await Promise.all([join(code, c), join(code, d)]);
    expect(r.filter((x) => x.group).length).toBe(1);
    expect(r.filter((x) => x.error === 'LINK_OVER').length).toBe(1);
    const inside = r[0].group ? c : d;
    expect((await join(code, inside)).group.id).toBe(gid); // already in: no second place taken
    const l = (await call('GET', `/v1/groups/${gid}/links`, undefined, a)).links.find((x: { code: string }) => x.code === code);
    expect([l.uses, l.joined.map((x: { id: string }) => x.id)]).toEqual([1, [inside.id]]);
    await wait(300);
    const ev = (await call('GET', '/v1/inbox', undefined, b)).events;
    expect(ev.some((e: { action?: string; actor?: string }) => e.action === 'joined' && e.actor === inside.id)).toBe(true);
    await leave(inside);
  });

  it('stop at their time, and when turned off', async () => {
    const code = await make({ seconds: 3600 });
    expect((await call('GET', `/v1/join/${code}`, undefined, c)).group.name).toBe('L');
    sql(`UPDATE group_links SET expires_at = 1 WHERE code = '${code}'`);
    expect((await join(code, c)).error).toBe('LINK_OVER');
    const two = await make();
    await call('DELETE', `/v1/groups/${gid}/links/${two}`, undefined, a);
    expect((await join(two, c)).error).toBe('LINK_OVER');
    const again = (await call('DELETE', `/v1/groups/${gid}/links/${two}`, undefined, a)).links;
    expect(again.some((x: { code: string }) => x.code === two)).toBe(false);
  });

  it("don't bring back someone an admin removed", async () => {
    const code = await make();
    await join(code, c);
    await call('DELETE', `/v1/groups/${gid}/members/${c.id}`, undefined, a);
    expect((await join(code, c)).error).toBe('REMOVED');
    await call('POST', `/v1/groups/${gid}/members`, { add: [c.id] }, a);
    await leave(c);
    expect((await join(code, c)).group.id).toBe(gid); // left by themselves
  });
});

describe('member tags', () => {
  it('are given by admins and seen by everyone', async () => {
    const put = (u: User, tag: string) => call('PUT', `/v1/groups/${gid}/members/${b.id}/tag`, { tag, color: 2 }, u);
    expect((await put(b, 'Founder')).error).toBe('ADMIN_ONLY');
    expect((await put(a, '  Chartered   accountant of all ')).status).toBe(200);
    const seen = async () => (await call('GET', `/v1/groups/${gid}`, undefined, c)).group.members.find((x: { id: string }) => x.id === b.id);
    expect([(await seen()).tag, (await seen()).tag_color]).toEqual(['Chartered accountant', 2]);
    await put(a, '');
    expect((await seen()).tag).toBeNull();
    expect((await call('PUT', `/v1/groups/${gid}/members/${d.id}/tag`, { tag: 'x' }, a)).error).toBe('NOT_A_MEMBER');
  });
});
