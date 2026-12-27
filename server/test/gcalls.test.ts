import { beforeAll, describe, expect, it } from 'vitest';
import { call, login, sql, wait, type User } from './helpers';

let a: User, b: User, c: User;
beforeAll(async () => {
  sql('DELETE FROM otp_requests'); // the limit per address is shared by all tests
  [a, b, c] = [await login('9811000001'), await login('9811000002'), await login('9811000003')];
  sql('DELETE FROM otp_requests');
});
const ids = (r: { group: { members: { id: string }[] } }) => r.group.members.map((x) => x.id);

describe('blocked people', () => {
  it("can't pull each other into groups or calls, whoever blocked", async () => {
    await call('PUT', `/v1/blocks/${b.id}`, undefined, a);
    const g = await call('POST', '/v1/groups', { name: 'G', members: [a.id, c.id] }, b);
    expect(ids(g)).toContain(c.id);
    expect(ids(g)).not.toContain(a.id);
    expect(ids(await call('POST', `/v1/groups/${g.group.id}/members`, { add: [a.id] }, b))).not.toContain(a.id);
    const add = (people: string[], u: User, callId: string, upgradePeer?: string) => call('POST', '/v1/gcalls/adhoc', { people, callId, upgradePeer }, u);
    expect((await add([a.id], b, 'grp-x1')).error).toBe('CANT_CALL');
    expect((await add([c.id, a.id], b, 'grp-x2', c.id)).error).toBe('CANT_CALL');
    expect((await add([b.id], a, 'grp-x3')).error).toBe('CANT_CALL');
    // Someone else can still be added; the blocked one isn't part of that call.
    expect((await add([c.id, a.id], b, 'grp-x4')).status).toBe(200);
    expect((await call('GET', '/v1/gcalls/grp-x4', undefined, c)).status).toBe(200);
    expect((await call('GET', '/v1/gcalls/grp-x4', undefined, a)).status).toBe(404);
    await call('DELETE', `/v1/blocks/${b.id}`, undefined, a);
    expect((await add([a.id], b, 'grp-x5')).status).toBe(200);
  });
});

describe('group calls', () => {
  it('forget a phone that went silent, so the next call rings', async () => {
    const gid = (await call('POST', '/v1/groups', { name: 'H', members: [b.id, c.id] }, a)).group.id;
    const start = (id: string, u: User) => call('POST', '/v1/gcalls', { groupId: gid, callId: id }, u);
    const join = (id: string, u: User, body?: object) => call('POST', `/v1/gcalls/${id}/join`, body, u);
    const alive = (id: string, u: User) => call('POST', `/v1/gcalls/${id}/alive`, undefined, u);
    await start('grp-h1', a);
    await join('grp-h1', a, { alive: true });
    await join('grp-h1', b); // an older app: no signs of life expected from it
    expect(await start('grp-h2', c)).toMatchObject({ callId: 'grp-h1', existing: true });
    expect(await alive('grp-h1', a)).toMatchObject({ ended: false, people: [b.id] });
    sql(`UPDATE group_call_members SET seen_at = seen_at - 100000 WHERE call_id = 'grp-h1'`);
    expect((await alive('grp-h1', b)).people).toEqual([]);
    expect((await alive('grp-h1', a)).people).toEqual([b.id]); // its network is back
    await call('POST', '/v1/gcalls/grp-h1/leave', undefined, b);
    sql(`UPDATE group_call_members SET seen_at = seen_at - 100000 WHERE call_id = 'grp-h1'`);
    expect(await start('grp-h3', c)).toMatchObject({ callId: 'grp-h3', existing: false });
    expect((await alive('grp-h1', b)).ended).toBe(true);
  });

  it('pass "on hold" on', async () => {
    const heard: string[] = [];
    const w = new WebSocket('ws://127.0.0.1:8799/v1/ws', { headers: { authorization: `Bearer ${b.token}` } } as never);
    w.onmessage = (e) => heard.push(String(e.data));
    await new Promise((r, x) => ((w.onopen = r), (w.onerror = x)));
    await call('POST', '/v1/calls', { to: b.id, callId: 'hold1', offer: 'o', video: true }, a);
    expect((await call('POST', '/v1/calls/hold1/signal', { action: 'hold', data: 'on' }, a)).status).toBe(200);
    expect((await call('POST', '/v1/gcalls/grp-h1/signal', { to: b.id, kind: 'hold', data: 'on' }, a)).status).toBe(200);
    await wait(300);
    expect(heard.filter((x) => x.includes('"action":"hold"') && x.includes('"data":"on"')).length).toBe(2);
    w.close();
  });
});
