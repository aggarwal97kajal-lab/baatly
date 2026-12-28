import { beforeAll, describe, expect, it } from 'vitest';
import { B, call, login, sql, wait, type User } from './helpers';

let a: User, b: User, c: User;
const DAY = 86_400_000;
beforeAll(async () => {
  sql('DELETE FROM otp_requests');
  [a, b, c] = [await login('9812000001'), await login('9812000002'), await login('9812000003')];
  sql('DELETE FROM otp_requests');
});

describe('stories and blocking', () => {
  it('a block also hides what was posted before it, both ways', async () => {
    const post = async (u: User, v: User) => (await call('POST', '/v1/status', { body: 'x', keys: { [u.id]: 'k', [v.id]: 'k' } }, u)).id as string;
    const [mine, theirs] = [await post(a, b), await post(b, a)];
    const feed = async (u: User) => (await call('GET', '/v1/status/feed', undefined, u)).statuses.map((s: { id: string }) => s.id);
    expect([await feed(b), await feed(a)]).toEqual([[mine], [theirs]]);
    const heard: string[] = [];
    const w = new WebSocket('ws://127.0.0.1:8799/v1/ws', { headers: { authorization: `Bearer ${b.token}` } } as never);
    w.onmessage = (e) => heard.push(String(e.data));
    await new Promise((r, x) => ((w.onopen = r), (w.onerror = x)));
    await call('PUT', `/v1/blocks/${b.id}`, undefined, a);
    await wait(300);
    expect(heard.some((x) => x.includes(mine) && x.includes('"deleted":true'))).toBe(true);
    w.close();
    expect([await feed(b), await feed(a)]).toEqual([[], []]);
    for (const [what, how] of [['body', 'GET'], ['view', 'POST'], ['like', 'POST']]) expect((await call(how, `/v1/status/${mine}/${what}`, how === 'POST' ? {} : undefined, b)).status).toBe(404);
    expect((await call('GET', `/v1/status/${mine}/body`, undefined, a)).status).toBe(200);
    await call('DELETE', `/v1/blocks/${b.id}`, undefined, a);
    expect(await feed(b)).toEqual([mine]);
  });
});

describe('limits', () => {
  it('stop a script from filling the storage', async () => {
    const day = Math.floor(Date.now() / DAY);
    sql(`INSERT INTO rate_limits (k, n, expires) VALUES ('story:${c.id}:${day}', 100, ${Date.now() + DAY}) ON CONFLICT(k) DO UPDATE SET n = 100`);
    expect((await call('POST', '/v1/status', { body: 'x', keys: { [c.id]: 'k' } }, c)).message).toContain('100 stories a day');
    const big = (size: number) => call('POST', '/v1/media/big', { size }, c);
    expect((await big(2e9)).upload).toBeTruthy();
    sql(`INSERT INTO media (id, owner_id, size, created_at) VALUES ('full1', '${c.id}', ${9.5 * 1024 ** 3}, ${Date.now()}), ('old1', '${a.id}', ${9.5 * 1024 ** 3}, ${Date.now() - 2 * DAY})`);
    expect((await big(2e9)).error).toBe('DAY_FULL');
    expect((await call('POST', '/v1/media/big', { size: 2e9 }, a)).status).toBe(200); // yesterday's don't count
    const up = await fetch(`${B}/v1/media`, { method: 'POST', headers: { authorization: `Bearer ${c.token}` }, body: new Uint8Array(1000) });
    expect(up.status).toBe(200);
  });
});

describe('every night', () => {
  it('only what nobody needs any more is removed', async () => {
    const t = Date.now();
    sql(`INSERT INTO inbox (id, to_user, event, created_at) VALUES ('i-old', 'gone', '{}', ${t - 61 * DAY}), ('i-new', 'gone', '{}', ${t - 59 * DAY})`);
    for (const [id, days] of [['old', 31], ['new', 29]] as const) {
      sql(`INSERT INTO calls (id, caller, callee, video, offer, created_at) VALUES ('c-${id}', 'x', 'y', 0, '', ${t - days * DAY})`);
      sql(`INSERT INTO group_calls (id, group_id, creator, created_at) VALUES ('g-${id}', 'x', 'x', ${t - days * DAY})`);
      sql(`INSERT INTO adhoc_call_members (call_id, user_id) VALUES ('g-${id}', 'x')`);
      sql(`INSERT INTO group_call_members (call_id, user_id, joined_at) VALUES ('g-${id}', 'x', ${t - days * DAY})`);
    }
    const left = () => sql<{ id: string }>("SELECT id FROM inbox WHERE to_user = 'gone' UNION ALL SELECT id FROM calls WHERE caller = 'x' UNION ALL SELECT id FROM group_calls WHERE creator = 'x' UNION ALL SELECT 'a-' || call_id FROM adhoc_call_members WHERE user_id = 'x' UNION ALL SELECT 'm-' || call_id FROM group_call_members WHERE user_id = 'x'").map((x) => x.id).sort();
    const run = (hour: number) => fetch(`${B}/cdn-cgi/handler/scheduled?cron=0+*+*+*+*&time=${Date.UTC(2026, 11, 27, hour)}`).then((r) => r.text());
    // sql() blocks for seconds, and the kept connection may be closed by then: once more on a new one.
    const cron = (hour: number) => run(hour).catch(() => run(hour));
    expect(await cron(5)).toBe('ok');
    expect(left()).toHaveLength(10);
    await cron(21);
    expect(left()).toEqual(['a-g-new', 'c-new', 'g-new', 'i-new', 'm-g-new']);
    expect((await call('GET', '/v1/me', undefined, a)).status).toBe(200);
  });
});

describe('a deleted account', () => {
  it('sends nothing any more, and leaves its groups an admin', async () => {
    const gid = (await call('POST', '/v1/groups', { name: 'K', members: [b.id, c.id] }, a)).group.id;
    const plan = (u: User, id: string) => call('POST', '/v1/scheduled', { id, at: Date.now() + 4000, path: '/v1/messages', body: { to: b.id, msgId: id, body: 'x' } }, u);
    expect((await plan(a, 'sch-gone')).status).toBe(200);
    expect((await plan(c, 'sch-stays')).status).toBe(200);
    expect((await call('DELETE', '/v1/me', undefined, a)).status).toBe(200);
    const g = (await call('GET', `/v1/groups/${gid}`, undefined, b)).group;
    expect(g.members.map((m: { id: string }) => m.id).sort()).toEqual([b.id, c.id].sort());
    expect(g.members.filter((m: { role: string }) => m.role === 'admin')).toHaveLength(1);
    await wait(6000);
    const got = sql<{ event: string }>(`SELECT event FROM inbox WHERE to_user = '${b.id}'`).map((x) => JSON.parse(x.event));
    expect(got.map((e) => e.msgId).filter(Boolean)).toEqual(['sch-stays']);
    expect(got.some((e) => e.type === 'group' && e.action === 'left')).toBe(true);
  });
});
