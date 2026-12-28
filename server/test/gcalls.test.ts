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

describe('voice chats', () => {
  const listen = async (u: User) => {
    const got: Record<string, unknown>[] = [];
    const w = new WebSocket('ws://127.0.0.1:8799/v1/ws', { headers: { authorization: `Bearer ${u.token}` } } as never);
    w.onmessage = (e) => String(e.data).startsWith('{') && got.push(JSON.parse(String(e.data)));
    await new Promise((r, x) => ((w.onopen = r), (w.onerror = x)));
    return { got, close: () => w.close() };
  };
  const rooms = async (u: User) => (await call('GET', '/v1/voice', undefined, u)).rooms as { callId: string; chat: string; people: string[] }[];
  const act = (id: string, what: string, u: User) => call('POST', `/v1/gcalls/${id}/${what}`, { alive: true }, u);

  it('in a group: nobody rings, everyone sees who is in, the last one out ends it', async () => {
    const gid = (await call('POST', '/v1/groups', { name: 'V', members: [b.id, c.id] }, a)).group.id;
    const w = await listen(b);
    expect(await call('POST', '/v1/voice', { groupId: gid, callId: 'grp-v1' }, a)).toMatchObject({ callId: 'grp-v1', existing: false });
    expect(await call('POST', '/v1/voice', { groupId: gid, callId: 'grp-v2' }, b)).toMatchObject({ callId: 'grp-v1', existing: true });
    expect(await rooms(b)).toEqual([]); // nobody in it yet
    await act('grp-v1', 'join', a);
    expect(await rooms(c)).toEqual([{ callId: 'grp-v1', chat: gid, people: [a.id] }]);
    expect((await act('grp-v1', 'join', b)).people).toEqual([a.id]);
    await wait(600);
    expect(w.got.some((e) => e.type === 'gcall' && e.action === 'ring')).toBe(false);
    expect(w.got.filter((e) => e.type === 'voice' && e.action === 'started')).toHaveLength(1);
    expect(w.got.filter((e) => e.type === 'voice' && e.action === 'state').map((e) => (e.people as string[]).length)).toContain(2);
    // A real call in the same group is something else.
    expect(await call('POST', '/v1/gcalls', { groupId: gid, callId: 'grp-v3' }, c)).toMatchObject({ callId: 'grp-v3', existing: false });
    // b's phone dies: a's next word takes it out, and a word from b brings it back.
    sql(`UPDATE group_call_members SET seen_at = seen_at - 100000 WHERE call_id = 'grp-v1' AND user_id = '${b.id}'`);
    expect(await act('grp-v1', 'alive', a)).toMatchObject({ ended: false, people: [] });
    expect(await act('grp-v1', 'alive', b)).toMatchObject({ ended: false, people: [a.id] });
    await act('grp-v1', 'leave', a);
    expect((await rooms(a))[0].people).toEqual([b.id]);
    await act('grp-v1', 'leave', b);
    expect(await rooms(a)).toEqual([]);
    expect((await act('grp-v1', 'join', a)).status).toBe(410);
    await wait(500);
    expect(w.got.filter((e) => e.type === 'voice' && e.action === 'state').at(-1)!.people).toEqual([]);
    w.close();
  });

  it('for two: only theirs, never across a block, up to 8 in a group', async () => {
    expect((await call('POST', '/v1/voice', { to: b.id, callId: 'grp-w1' }, a)).status).toBe(200);
    await act('grp-w1', 'join', a);
    expect(await rooms(b)).toEqual([{ callId: 'grp-w1', chat: a.id, people: [a.id] }]);
    expect(await rooms(c)).toEqual([]);
    expect((await act('grp-w1', 'join', c)).status).toBe(404);
    expect((await call('POST', '/v1/voice', { groupId: `dm:${[a.id, b.id].sort().join('|')}`, callId: 'grp-w2' }, c)).status).toBe(404);
    await call('PUT', `/v1/blocks/${b.id}`, undefined, a);
    expect((await act('grp-w1', 'join', b)).status).toBe(403);
    expect((await call('POST', '/v1/voice', { to: a.id, callId: 'grp-w3' }, b)).status).toBe(403);
    await call('DELETE', `/v1/blocks/${b.id}`, undefined, a);
    const gid = (await call('POST', '/v1/groups', { name: 'F', members: [b.id] }, a)).group.id;
    await call('POST', '/v1/voice', { groupId: gid, callId: 'grp-f1' }, a);
    sql(Array.from({ length: 8 }, (_, i) => `INSERT INTO group_call_members (call_id, user_id, joined_at, seen_at) VALUES ('grp-f1', 'x${i}', ${Date.now()}, ${Date.now()});`).join(' '));
    expect(await act('grp-f1', 'join', a)).toMatchObject({ status: 409, error: 'CALL_FULL' });
  });
});

describe('a reason with a call', () => {
  it('goes along sealed, also for a phone that was off, and never delays or breaks the call', async () => {
    const heard: Record<string, unknown>[] = [];
    const w = new WebSocket('ws://127.0.0.1:8799/v1/ws', { headers: { authorization: `Bearer ${b.token}` } } as never);
    w.onmessage = (e) => String(e.data).startsWith('{') && heard.push(JSON.parse(String(e.data)));
    await new Promise((r, x) => ((w.onopen = r), (w.onerror = x)));
    await call('PUT', '/v1/push/token', { token: 'about-test-phone-token-0123' }, b);
    expect((await call('POST', '/v1/calls', { to: b.id, callId: 'ab1', offer: 'o', note: 'sealed-note' }, a)).status).toBe(200);
    expect((await call('GET', '/v1/calls/ab1', undefined, b)).call).toMatchObject({ status: 'ringing', note: 'sealed-note' });
    expect((await call('POST', '/v1/calls', { to: b.id, callId: 'ab2', offer: 'o', note: 'x'.repeat(5000) }, a)).status).toBe(200);
    expect((await call('GET', '/v1/calls/ab2', undefined, b)).call.note).toBeNull();
    await wait(400);
    expect(heard.find((e) => e.callId === 'ab1')).toMatchObject({ action: 'offer', note: 'sealed-note' });
    await call('POST', '/v1/calls/ab1/signal', { action: 'end' }, a);
    expect((await call('GET', '/v1/calls/recent', undefined, b)).calls.find((x: { id: string }) => x.id === 'ab1')).toMatchObject({ status: 'missed', note: 'sealed-note' });
    const pushes = ((await (await fetch('http://127.0.0.1:8796/pushes')).json()) as { data: Record<string, string> }[]).filter((x) => x.data.callId === 'ab1').map((x) => [x.data.type, x.data.note]);
    expect(pushes).toEqual([['call', 'sealed-note'], ['missed_call', 'sealed-note']]);
    w.close();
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
