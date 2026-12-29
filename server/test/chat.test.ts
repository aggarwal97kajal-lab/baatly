import { beforeAll, describe, expect, it } from 'vitest';
import { B, call, login, sql, wait, type User } from './helpers';
import { percentile, routeOf } from '../src/metrics';
import { fetchT } from '../src/util';

let a: User, b: User, c: User;
beforeAll(async () => {
  sql('DELETE FROM otp_requests');
  a = await login('9700000001', 'Asha');
  b = await login('9700000002', 'Bina');
  c = await login('9700000003', 'Chand');
});
const inbox = async (u: User) => (await call('GET', '/v1/inbox', undefined, u)).events as { type: string; msgId?: string; from?: string; body?: string }[];

describe('messages', () => {
  it('reach the right person, once, and nobody else', async () => {
    expect((await call('POST', '/v1/messages', { to: b.id, msgId: 'm1', body: 'sealed' }, a)).status).toBe(200);
    const got = (await inbox(b)).filter((e) => e.msgId === 'm1');
    expect(got).toHaveLength(1);
    expect(got[0]).toMatchObject({ from: a.id, body: 'sealed' });
    expect((await inbox(c)).some((e) => e.msgId === 'm1')).toBe(false);
  });

  it('too big for a push can be fetched for the notification, only by the receiver', async () => {
    const body = 'x'.repeat(9000);
    await call('POST', '/v1/messages', { to: b.id, msgId: 'big-1', body }, a);
    expect((await call('GET', '/v1/inbox/big-1', undefined, b)).event).toMatchObject({ from: a.id, body });
    expect((await call('GET', '/v1/inbox/big-1', undefined, c)).status).toBe(404);
    expect((await call('GET', '/v1/inbox/big-1', undefined, a)).status).toBe(404);
  });

  it('from someone blocked never arrive, and they are not told', async () => {
    await call('PUT', `/v1/blocks/${c.id}`, undefined, b);
    expect((await call('POST', '/v1/messages', { to: b.id, msgId: 'm2', body: 'x' }, c)).status).toBe(200);
    expect((await inbox(b)).some((e) => e.msgId === 'm2')).toBe(false);
  });

  it('deleted for everyone leave the server, with their files, but only by the sender', async () => {
    const up = async (u: User) => (await (await fetch(`${B}/v1/media`, { method: 'POST', headers: { authorization: `Bearer ${u.token}` }, body: 'secret' })).json()).id as string;
    const mine = await up(a), theirs = await up(b);
    await call('POST', '/v1/messages', { to: b.id, msgId: 'm3', body: 'x' }, a);
    await call('POST', '/v1/messages/recall', { msgId: 'm3', to: [b.id], media: [mine] }, c);
    expect((await call('GET', `/v1/media/${mine}`, undefined, b)).status).toBe(200);
    await call('POST', '/v1/messages/recall', { msgId: 'm3', to: [b.id], media: [mine, theirs] }, a);
    expect((await call('GET', `/v1/media/${mine}`, undefined, b)).status).toBe(404);
    expect((await call('GET', `/v1/media/${theirs}`, undefined, b)).status).toBe(200);
    expect((await inbox(b)).some((e) => e.msgId === 'm3')).toBe(false);
  });

  it('deleted for everyone also leave the notification', async () => {
    const [d, e] = [await login('9844400031'), await login('9844400032')];
    await call('PUT', `/v1/blocks/${c.id}`, undefined, d);
    await call('PUT', '/v1/push/token', { token: 'gone-test-phone-token-01234' }, d);
    await call('POST', '/v1/messages/recall', { msgId: 'gone-1', to: [d.id] }, e);
    await call('POST', '/v1/messages/recall', { msgId: 'gone-1', to: [d.id] }, c); // blocked: tells nothing
    await wait(1200);
    const got = ((await (await fetch('http://127.0.0.1:8796/pushes')).json()) as { data: Record<string, string> }[]).filter((x) => x.data.msgId === 'gone-1').map((x) => x.data);
    expect(got).toHaveLength(1);
    expect(got[0]).toMatchObject({ type: 'gone', chat: e.id, fromId: e.id, acct: d.id, title: '', preview: '' });
    expect(got[0].dt).toBeUndefined();
  });
});

describe('an answer from a chat bubble', () => {
  it('is accepted at once and arrives, once, with everything else the same', async () => {
    const say = (body: object, by = a) => call('POST', '/v1/messages?q=1', body, by);
    const t = Date.now();
    for (let i = 0; i < 5; i++) expect((await say({ to: b.id, msgId: `fast-${i}`, body: `sealed${i}` })).status).toBe(200);
    console.log('fast sends, ms each:', (Date.now() - t) / 5);
    await wait(700);
    const got = (await inbox(b)).filter((e) => e.msgId?.startsWith('fast-'));
    expect(got.map((e) => [e.msgId, e.from, e.body])).toEqual([0, 1, 2, 3, 4].map((i) => [`fast-${i}`, a.id, `sealed${i}`]));
    expect((await say({ to: b.id, msgId: 'fast-x', body: '' })).status).toBe(400);
    expect((await call('POST', '/v1/messages?q=1', { to: b.id, msgId: 'fast-y', body: 'x' })).status).toBe(401);
    // Blocked: one tick, never delivered.
    expect((await say({ to: b.id, msgId: 'fast-z', body: 'x' }, c)).status).toBe(200);
    await wait(500);
    expect((await inbox(b)).some((e) => e.msgId === 'fast-z')).toBe(false);
  });
});

describe('ticks for a chat bubble', () => {
  it('can be asked for without taking them from the app, and only about one chat', async () => {
    const say = (by: User, ids: string[], status: string, group?: string) => call('POST', '/v1/receipts', { to: a.id, msgIds: ids, status, group }, by);
    await say(b, ['t1', 't2'], 'delivered');
    await say(b, ['t1'], 'read');
    await say(b, ['t3'], 'read', 'g1');
    await say(c, ['t4'], 'read');
    const ask = async (q: string, by = a) => (await call('GET', `/v1/receipts?${q}`, undefined, by)).receipts;
    for (let n = 0; n < 2; n++) {
      expect(await ask(`from=${b.id}`)).toEqual([
        { from: b.id, msgIds: ['t1'], status: 'read' },
        { from: b.id, msgIds: ['t1', 't2'], status: 'delivered' },
      ]);
    }
    expect(await ask('group=g1')).toEqual([{ from: b.id, msgIds: ['t3'], status: 'read' }]);
    expect(await ask(`from=${b.id}`, c)).toEqual([]);
    expect((await inbox(a)).filter((e) => e.type === 'receipt')).toHaveLength(4);
  });
});

describe('notifications (job queue)', () => {
  const sent = async (id: string) => ((await (await fetch('http://127.0.0.1:8796/pushes')).json()) as { token: string; data: Record<string, string>; at: number }[]).filter((x) => x.data.msgId === id);
  const phone = (u: User, name: string) => call('PUT', '/v1/push/token', { token: `${name}-${'x'.repeat(30)}` }, u);
  const online = async (u: User, ack: boolean) => {
    const w = new WebSocket(`ws://127.0.0.1:8799/v1/ws?token=${u.token}`, { headers: { authorization: `Bearer ${u.token}` } } as never);
    w.onmessage = (e) => {
      const ev = JSON.parse(String(e.data));
      if (ack && ev.id) void call('POST', '/v1/inbox/ack', { ids: [ev.id] }, u);
    };
    await new Promise((r, x) => ((w.onopen = r), (w.onerror = x)));
    return w;
  };

  it('go out at once to a phone that is off', async () => {
    await phone(b, 'bina');
    const t = Date.now();
    await call('POST', '/v1/messages', { to: b.id, msgId: 'n1', body: 'sealed' }, a);
    await wait(1200);
    const p = await sent('n1');
    expect(p).toHaveLength(1);
    expect(p[0].at - t).toBeLessThan(500);
    expect(p[0].data).toMatchObject({ title: 'Asha', body: 'sealed', fromId: a.id, chat: a.id });
  });

  it('are skipped when the phone already has the message, and sent when it stays silent', async () => {
    let w = await online(b, true);
    await call('POST', '/v1/messages', { to: b.id, msgId: 'n2', body: 'x' }, a);
    await wait(1500);
    expect(await sent('n2')).toHaveLength(0);
    w.close();
    await wait(300);
    w = await online(b, false);
    await call('POST', '/v1/messages', { to: b.id, msgId: 'n3', body: 'x' }, a);
    await wait(300);
    expect(await sent('n3')).toHaveLength(0);
    await wait(1700);
    expect(await sent('n3')).toHaveLength(1);
    w.close();
  });

  it('go only to phones that are still logged in, and not for a muted chat', async () => {
    const d = await login('9700000061', 'Dev');
    await phone(d, 'dev');
    await call('POST', '/v1/messages', { to: d.id, msgId: 'm1', body: 'x' }, a);
    await call('PUT', '/v1/mutes', { peer: a.id, until: Date.now() + 60_000 }, d);
    await call('POST', '/v1/messages', { to: d.id, msgId: 'm2', body: 'x' }, a);
    await call('PUT', '/v1/mutes', { peer: a.id, until: null }, d);
    await call('POST', '/v1/messages', { to: d.id, msgId: 'm3', body: 'x' }, a);
    await phone(d, 'second');
    await call('POST', '/v1/messages', { to: d.id, msgId: 'm4', body: 'x' }, a);
    await wait(500);
    await call('POST', '/v1/auth/logout', {}, d);
    await call('POST', '/v1/messages', { to: d.id, msgId: 'm5', body: 'x' }, a);
    await wait(900);
    const n = [];
    for (const id of ['m1', 'm2', 'm3', 'm4', 'm5']) n.push((await sent(id)).length);
    expect(n).toEqual([1, 0, 1, 2, 0]);
  });

  it('let the phone say "it is here" by itself, for that message only', async () => {
    await call('POST', '/v1/messages', { to: b.id, msgId: 'n9', body: 'x' }, a);
    await wait(900);
    const d = (await sent('n9'))[0].data;
    expect(d.du).toMatch(/^https:\/\/.*\/v1\/delivered$/);
    const say = (x = {}) => call('POST', '/v1/delivered', { to: d.acct, from: d.fromId, msgId: d.msgId, dt: d.dt, ...x });
    expect((await say({ msgId: 'n1' })).status).toBe(403);
    expect((await say({ from: b.id })).status).toBe(403);
    expect((await say({ dt: '' })).status).toBe(403);
    expect((await say()).status).toBe(200);
    const got = (await call('GET', '/v1/inbox', undefined, a)).events.filter((e: { msgIds?: string[] }) => e.msgIds?.includes('n9'));
    expect(got).toMatchObject([{ type: 'receipt', from: b.id, status: 'delivered' }]);
  });

  it('are tried again when Google is busy, but only on the phone that failed', async () => {
    await phone(c, 'chand');
    await phone(c, 'busy');
    await call('POST', '/v1/messages', { to: c.id, msgId: 'n4', body: 'x' }, a);
    await wait(1500);
    expect(await sent('n4')).toHaveLength(1);
    await wait(6000);
    expect((await sent('n4')).map((x) => x.token.split('-')[0]).sort()).toEqual(['busy', 'chand']);
  });

  it('of a group carry the group and who wrote', async () => {
    const g = (await call('POST', '/v1/groups', { name: 'Team', members: [b.id, c.id] }, a)).group;
    expect(g.members).toHaveLength(3);
    await call('POST', `/v1/groups/${g.id}/messages`, { msgId: 'n5', bodies: { [b.id]: 'for-b', [c.id]: 'for-c' } }, a);
    await wait(1500);
    const p = await sent('n5');
    expect(p.find((x) => x.token.startsWith('bina'))!.data).toMatchObject({ title: 'Team', sender: 'Asha', body: 'for-b', group: g.id });
    expect(p.find((x) => x.token.startsWith('chand'))!.data.body).toBe('for-c');
  });
});

describe('lists', () => {
  it('come page by page, in order, without gaps or repeats', async () => {
    const d = await login('9700000004');
    for (let i = 0; i < 7; i++) await call('POST', '/v1/messages', { to: d.id, msgId: `p${i}`, body: 'x' }, a);
    const got: string[] = [];
    let next = '', pages = 0;
    do {
      const r = await call('GET', `/v1/inbox?limit=3${next ? `&after=${encodeURIComponent(next)}` : ''}`, undefined, d);
      got.push(...r.events.map((e: { msgId: string }) => e.msgId));
      next = r.next;
      pages++;
    } while (next);
    expect(got).toEqual(['p0', 'p1', 'p2', 'p3', 'p4', 'p5', 'p6']);
    expect(pages).toBe(3);
    expect((await inbox(d)).length).toBe(7); // apps from before paging

    sql(`INSERT INTO channels (id, name, description, owner, followers, created_at) WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 45) SELECT 'chan' || i, 'Zeta ' || i, '', '${a.id}', i, 1 FROM n`);
    const one = await call('GET', '/v1/channels/explore?q=zeta', undefined, d);
    const two = await call('GET', '/v1/channels/explore?q=zeta&page=1', undefined, d);
    expect([one.channels.length, one.more, two.channels.length, two.more]).toEqual([30, true, 15, false]);
    expect(new Set([...one.channels, ...two.channels].map((x: { id: string }) => x.id)).size).toBe(45);
  });

  it('of people and groups are the same as one by one', async () => {
    const people = await call('POST', '/v1/users/batch', { ids: [a.id, c.id, 'nobody'] }, b);
    expect(people.users).toHaveLength(2);
    for (const x of people.users) expect(x).toEqual((await call('GET', `/v1/users/${x.id}`, undefined, b)).user);
    await call('POST', '/v1/groups', { name: 'Two', members: [b.id] }, a); // not by c: b has blocked them
    const { groups } = await call('GET', '/v1/groups', undefined, b);
    expect(groups.map((g: { name: string }) => g.name).sort()).toEqual(['Team', 'Two']);
    for (const g of groups) expect(g).toEqual((await call('GET', `/v1/groups/${g.id}`, undefined, b)).group);
  });
});

describe('Split Identity', () => {
  it('shows each person only what is meant for them', async () => {
    // Someone I only just saved comes back with the number I saved.
    expect((await call('POST', '/v1/contacts/match', { numbers: [b.number] }, a)).users[0].phone).toMatch(/^\+91\d{10}$/);
    await call('PUT', '/v1/me/identities/office', { name: 'A. Sharma', about: 'Finance', people: [b.id] }, a);
    await call('PUT', '/v1/me/identities/unknown', { name: 'A', about: '' }, a);
    const see = async (u: User) => (await call('GET', `/v1/users/${a.id}`, undefined, u)).user;
    expect((await see(b)).name).toBe('A. Sharma');
    expect((await see(c)).name).toBe('A');
    expect(JSON.stringify(await see(c))).not.toContain('Asha');
    expect((await see(a)).name).toBe('Asha');
    // The same in a group's list, where someone may choose one for all.
    const g = (await call('POST', '/v1/groups', { name: 'Mixed', members: [b.id, c.id] }, a)).group;
    const inGroup = async (u: User) => (await call('GET', `/v1/groups/${g.id}`, undefined, u)).group.members.find((x: { id: string }) => x.id === a.id);
    expect((await inGroup(b)).name).toBe('A. Sharma');
    expect(JSON.stringify(await inGroup(c))).not.toMatch(/Asha|Sharma|office/);
    await call('PUT', `/v1/groups/${g.id}/identity`, { kind: 'office' }, a);
    expect((await inGroup(c)).as.name).toBe('A. Sharma');
    await call('POST', '/v1/messages', { to: c.id, msgId: 'si', body: 'x' }, a);
    await wait(1200);
    const told = ((await (await fetch('http://127.0.0.1:8796/pushes')).json()) as { data: Record<string, string> }[]).filter((x) => x.data.msgId === 'si');
    expect(told[0].data.title).toBe('A');
    expect(Object.keys((await call('GET', '/v1/me/identities', undefined, b)).people)).toHaveLength(0);
  });
});

describe('monitoring', () => {
  it('works out percentiles', () => {
    expect(percentile([], 0.95)).toBeNull();
    expect(percentile([{ bucket: 100, n: 95 }, { bucket: 1000, n: 5 }], 0.95)).toBe(100);
    expect(percentile([{ bucket: 100, n: 90 }, { bucket: 1000, n: 10 }], 0.95)).toBe(875);
  });

  it('keeps ids out of the names of requests', () => {
    expect(routeOf('GET', '/v1/users/AbC-123_xyz/photo')).toBe('GET /v1/users/:id/photo');
    expect(routeOf('GET', '/v1/maps/u.1.s/tiles/x')).toBe('GET /v1/maps/*');
  });

  it('counts requests, and every answer has an id to find it by in the logs', async () => {
    const r = await call('GET', '/v1/me', undefined, a);
    expect(r.headers.get('x-request-id')).toBeTruthy();
    await wait(7000);
    const rows = sql<{ route: string; n: number }>('SELECT route, SUM(n) AS n FROM api_latency GROUP BY route');
    expect(rows.find((x) => x.route === 'GET /v1/me')!.n).toBeGreaterThan(0);
  });

  it('gives up on an outside service that hangs', async () => {
    const { createServer } = await import('node:http');
    const s = createServer(() => {}).listen(8797);
    const t = Date.now();
    await expect(fetchT('http://127.0.0.1:8797/', {}, 300)).rejects.toMatchObject({ status: 504, code: 'UPSTREAM_TIMEOUT' });
    expect(Date.now() - t).toBeLessThan(2000);
    s.closeAllConnections();
    s.close();
  });
});

describe('profile photo and cover', () => {
  const pic = 'A'.repeat(400);
  let d: User, e: User, f: User;
  const listen = async (u: User) => {
    const got: { type: string; user?: string; mini?: string; at: number }[] = [];
    const w = new WebSocket('ws://127.0.0.1:8799/v1/ws', { headers: { authorization: `Bearer ${u.token}` } } as never);
    w.onmessage = (m) => got.push({ ...JSON.parse(String(m.data)), at: Date.now() });
    await new Promise((r, x) => ((w.onopen = r), (w.onerror = x)));
    return { got, close: () => w.close() };
  };
  beforeAll(async () => {
    sql('DELETE FROM otp_requests');
    d = await login('9700000011', 'Devi');
    e = await login('9700000012', 'Esha');
    f = await login('9700000013', 'Farid');
    // Esha and Farid have Devi saved; Devi saved only Esha.
    sql(`INSERT INTO user_contacts (user_id, contact_id) VALUES ('${e.id}','${d.id}'), ('${f.id}','${d.id}'), ('${d.id}','${e.id}')`);
  });

  it('a new photo is there in a moment, only for people who may see it', async () => {
    const [we, wf] = [await listen(e), await listen(f)];
    const t = Date.now();
    expect((await call('POST', '/v1/me/photo/live', { mini: pic }, d)).status).toBe(200);
    await wait(500);
    const hit = we.got.find((x) => x.type === 'photo');
    expect(hit).toMatchObject({ user: d.id, mini: pic });
    expect(hit!.at - t).toBeLessThan(400);
    expect(wf.got.filter((x) => x.type === 'photo')).toHaveLength(1);

    await call('PUT', '/v1/me/privacy', { privacy: { photo: { m: 1 } } }, d);
    await call('POST', '/v1/me/photo/live', { mini: pic }, d);
    await wait(500);
    expect(we.got.filter((x) => x.type === 'photo')).toHaveLength(2);
    expect(wf.got.filter((x) => x.type === 'photo')).toHaveLength(1);

    await call('PUT', '/v1/me/identities/office', { name: 'D.', about: '', people: [e.id] }, d);
    await call('POST', '/v1/me/photo/live', { mini: pic }, d);
    await wait(500);
    expect(we.got.filter((x) => x.type === 'photo')).toHaveLength(2);
    expect((await call('POST', '/v1/me/photo/live', { mini: '<svg>'.repeat(20) }, d)).status).toBe(400);
    we.close();
    wf.close();
    await call('DELETE', '/v1/me/identities/office', undefined, d);
  });

  it('a cover follows the same rules, and goes when it is removed', async () => {
    const { ver } = await call('PUT', '/v1/me/cover', { photo: pic }, d);
    expect(ver).toBeGreaterThan(0);
    expect((await call('GET', `/v1/users/${d.id}`, undefined, e)).user.cover_ver).toBe(ver);
    expect((await call('GET', `/v1/users/${d.id}/cover`, undefined, e)).photo).toBe(pic);
    // Photo: my contacts only, and Farid isn't one.
    expect((await call('GET', `/v1/users/${d.id}`, undefined, f)).user.cover_ver).toBe(0);
    expect((await call('GET', `/v1/users/${d.id}/cover`, undefined, f)).status).toBe(404);
    await call('PUT', '/v1/me/identities/office', { name: 'D.', about: '', people: [e.id] }, d);
    expect((await call('GET', `/v1/users/${d.id}/cover`, undefined, e)).status).toBe(404);
    // Esha's circle gets a cover of its own; the main one stays hidden from her.
    const own = 'B'.repeat(400);
    const mine = await call('PUT', '/v1/me/identities/office/cover', { photo: own }, d);
    expect(mine.identities[0].cover_ver).toBeGreaterThan(0);
    expect((await call('GET', '/v1/me/identities/office/cover', undefined, d)).photo).toBe(own);
    expect((await call('GET', `/v1/users/${d.id}`, undefined, e)).user.cover_ver).toBe(mine.identities[0].cover_ver);
    expect((await call('GET', `/v1/users/${d.id}/cover`, undefined, e)).photo).toBe(own);
    expect((await call('GET', `/v1/users/${d.id}/cover`, undefined, f)).status).toBe(404);
    expect((await call('PUT', '/v1/me/identities/family/cover', { photo: own }, d)).status).toBe(400);
    // Changing the name keeps it.
    await call('PUT', '/v1/me/identities/office', { name: 'Devi S.', about: '' }, d);
    expect((await call('GET', `/v1/users/${d.id}/cover`, undefined, e)).photo).toBe(own);
    await call('PUT', '/v1/me/identities/office/cover', { photo: null }, d);
    expect((await call('GET', `/v1/users/${d.id}/cover`, undefined, e)).status).toBe(404);
    await call('DELETE', '/v1/me/identities/office', undefined, d);
    await call('DELETE', '/v1/me/cover', undefined, d);
    expect((await call('GET', `/v1/users/${d.id}/cover`, undefined, d)).status).toBe(404);
  });
});

describe('usernames instead of numbers', () => {
  let h: User, i: User, j: User;
  const find = (u: string, by: User) => call('GET', `/v1/users/find?u=${encodeURIComponent(u)}`, undefined, by);
  beforeAll(async () => {
    sql('DELETE FROM otp_requests');
    h = await login('9700000021', 'Harsh');
    i = await login('9700000022', 'Isha');
    j = await login('9700000023', 'Jaya');
    await call('PATCH', '/v1/me', { name: 'Isha', username: 'isha.k' }, i);
  });

  it('a number is seen only by people its owner saved, and by those who had it already', async () => {
    const seen = async (u: User, by: User) => (await call('GET', `/v1/users/${u.id}`, undefined, by)).user.phone;
    expect(await seen(i, h)).toBe('');
    sql(`INSERT INTO user_contacts (user_id, contact_id) VALUES ('${i.id}','${h.id}')`);
    expect(await seen(i, h)).toBe('+919700000022'); // Isha saved Harsh
    expect(await seen(h, i)).toBe('+919700000021'); // and so has his number
    expect(await seen(i, j)).toBe('');
    expect((await call('POST', '/v1/users/batch', { ids: [i.id] }, j)).users[0].phone).toBe('');
    // The same people in one group: each sees what is meant for them.
    const g = (await call('POST', '/v1/groups', { name: 'Mix', members: [h.id, j.id] }, i)).group;
    const inGroup = async (by: User) => Object.fromEntries((await call('GET', `/v1/groups/${g.id}`, undefined, by)).group.members.map((x: { id: string; phone: string; username: string }) => [x.id, x]));
    const forJaya = await inGroup(j);
    expect(forJaya[i.id]).toMatchObject({ phone: '', username: 'isha.k' });
    expect(forJaya[h.id].phone).toBe('');
    expect(forJaya[j.id].phone).toBe('+919700000023');
    expect((await inGroup(h))[i.id].phone).toBe('+919700000022');
    // Nothing on its way to a phone carries one either.
    await phoneOf(j);
    await call('POST', `/v1/groups/${g.id}/messages`, { msgId: 'num1', bodies: { [j.id]: 'x' } }, i);
    await call('POST', '/v1/messages', { to: j.id, msgId: 'num2', body: 'x' }, h);
    await wait(1500);
    const sent = JSON.stringify(((await (await fetch('http://127.0.0.1:8796/pushes')).json()) as { data: { msgId: string } }[]).filter((x) => x.data.msgId?.startsWith('num')));
    expect(sent).toContain('num2');
    expect(sent).not.toMatch(/97000000/);
  });
  const phoneOf = (u: User) => call('PUT', '/v1/push/token', { token: `tok-${u.id}-${'x'.repeat(20)}` }, u);

  it('finds someone by the exact username only, if they allow it', async () => {
    expect((await find('@Isha.K', j)).user).toMatchObject({ id: i.id, username: 'isha.k', phone: '' });
    expect((await find('isha', j)).status).toBe(404);
    expect((await find('isha.k', i)).status).toBe(404);
    expect((await find("' OR 1=1 --", j)).status).toBe(400);
    // Isha saved Harsh, but whoever looks for her username sees only that, from then on.
    expect((await find('isha.k', h)).user).toMatchObject({ id: i.id, phone: '' });
    const number = async () => (await call('GET', `/v1/users/${i.id}`, undefined, h)).user;
    expect((await number()).phone).toBe('');
    expect((await call('GET', `/v1/users/${h.id}`, undefined, i)).user.request).toBeUndefined(); // no request: she knows him
    sql(`INSERT INTO user_contacts (user_id, contact_id) VALUES ('${h.id}','${i.id}')`);
    expect((await number()).phone).toBe('+919700000022'); // now it is in his own phone book
    sql(`DELETE FROM user_contacts WHERE user_id = '${h.id}'`);
    await call('PUT', '/v1/me/privacy', { privacy: { find: 0 } }, i);
    expect((await find('isha.k', j)).status).toBe(404);
    await call('PUT', '/v1/me/privacy', { privacy: { online: 0 } }, i); // an older app
    expect((await find('isha.k', j)).status).toBe(404);
    await call('PUT', '/v1/me/privacy', { privacy: { find: 1 } }, i);
    await call('PUT', `/v1/blocks/${j.id}`, undefined, i);
    expect((await find('isha.k', j)).status).toBe(404);
    await call('DELETE', `/v1/blocks/${j.id}`, undefined, i);
  });

  it('until accepted: a request, no presence, no calls, no groups', async () => {
    const online = async () => (await call('GET', `/v1/users/${i.id}/presence`, undefined, j)).online;
    const w = new WebSocket('ws://127.0.0.1:8799/v1/ws', { headers: { authorization: `Bearer ${i.token}` } } as never);
    await new Promise((r, x) => ((w.onopen = r), (w.onerror = x)));
    await wait(200);
    const ring = (id: string) => call('POST', '/v1/calls', { to: i.id, callId: id, offer: 'o' }, j);
    const asked = async () => (await call('GET', `/v1/users/${j.id}`, undefined, i)).user.request;
    expect(await asked()).toBe(true);
    expect(await online()).toBe(false);
    expect((await ring('rq1')).error).toBe('NOT_ACCEPTED');
    expect(JSON.stringify((await call('POST', '/v1/groups', { name: 'Trap', members: [i.id, h.id] }, j)).group.members)).not.toContain(i.id);
    await phoneOf(i);
    await call('POST', '/v1/messages', { to: i.id, msgId: 'rq-m', body: 'x' }, j);
    expect((await call('POST', `/v1/users/${j.id}/accept`, {}, i)).status).toBe(200);
    expect(await asked()).toBeUndefined();
    expect(await online()).toBe(true);
    expect((await ring('rq2')).status).toBe(200);
    await find('isha.k', j); // looking again doesn't undo it
    expect(await asked()).toBeUndefined();
    w.close();
  });
});

describe('story likes and resharing', () => {
  let k: User, l: User, n: User;
  const story = (by: User, more = {}) => call('POST', '/v1/status', { body: 'sealed', keys: { [k.id]: 'x', [l.id]: 'x', [n.id]: 'x' }, ...more }, by);
  const seen = async (id: string, by: User) => (await call('GET', '/v1/status/feed', undefined, by)).statuses.find((s: { id: string }) => s.id === id);
  beforeAll(async () => {
    sql('DELETE FROM otp_requests');
    k = await login('9700000031', 'Kiran');
    l = await login('9700000032', 'Lata');
    n = await login('9700000033', 'Naresh');
  });

  it('a like shows who liked it, and can be taken back', async () => {
    const { id } = await story(k);
    expect(await seen(id, l)).toMatchObject({ liked: 0, viewed: 0, mentioned: 0 });
    expect((await call('POST', `/v1/status/${id}/like`, { on: true }, l)).status).toBe(200);
    expect(await seen(id, l)).toMatchObject({ liked: 1, viewed: 1 });
    expect((await call('GET', `/v1/status/${id}/views`, undefined, k)).views).toMatchObject([{ viewer_id: l.id, liked: 1, reshared: 0 }]);
    expect((await call('GET', '/v1/status/mine', undefined, k)).statuses.at(-1)).toMatchObject({ views: 1, likes: 1 });
    await call('POST', `/v1/status/${id}/like`, { on: false }, l);
    expect(await seen(id, l)).toMatchObject({ liked: 0, viewed: 1 });
    // Not my own, and not one I can't see.
    expect((await call('POST', `/v1/status/${id}/like`, { on: true }, k)).status).toBe(400);
    expect((await call('POST', `/v1/status/${id}/like`, { on: true }, b)).status).toBe(404);
  });

  it('only someone mentioned may reshare, and only when sharing is allowed', async () => {
    const open = (await story(k, { mentions: [l.id], allowShare: true })).id;
    const closed = (await story(k, { mentions: [l.id], allowShare: false })).id;
    expect(await seen(open, l)).toMatchObject({ mentioned: 1, allow_share: 1 });
    expect(await seen(closed, l)).toMatchObject({ mentioned: 1, allow_share: 0 });
    expect((await story(l, { reshareOf: closed })).status).toBe(403);
    expect((await story(n, { reshareOf: open })).status).toBe(403);
    expect((await story(l, { reshareOf: open })).status).toBe(200);
    expect((await call('GET', `/v1/status/${open}/views`, undefined, k)).views).toMatchObject([{ viewer_id: l.id, reshared: 1 }]);
  });
});

describe('public pages', () => {
  it('about, terms and privacy open without signing in', async () => {
    for (const [p, words] of [['/about', 'Download for Android'], ['/terms', 'Terms of Service'], ['/privacy', 'Privacy Policy']]) {
      const r = await fetch(B + p);
      expect(r.status).toBe(200);
      expect(await r.text()).toContain(words);
    }
  });
});
