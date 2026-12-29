import { describe, expect, it } from 'vitest';
import { B, call, login, sql, User, wait } from './helpers';

const K = 'A'.repeat(43);
const K2 = `B${'A'.repeat(42)}`;
type Web = { token: string; user: string; box: string };
const open = async (u: { token: string }) => {
  const w = new WebSocket('ws://127.0.0.1:8799/v1/ws', { headers: { authorization: `Bearer ${u.token}` } } as never);
  const got: Record<string, unknown>[] = [];
  w.onmessage = (e) => {
    try {
      got.push(JSON.parse(String(e.data)));
    } catch {}
  };
  await new Promise((r, x) => ((w.onopen = r), (w.onerror = x)));
  return { w, got, closed: () => w.readyState >= 2 };
};
async function link(u: User, device = 'Chrome on Windows', spot?: string): Promise<Web> {
  const l = await call('POST', '/v1/web/link', { pub: K, device, spot });
  expect((await call('POST', '/v1/web/approve', { id: l.id, eph: K2, box: 'sealed' }, u)).device).toBe(device);
  const c = await call('POST', '/v1/web/claim', { id: l.id, secret: l.secret });
  expect(c.ready).toBe(true);
  return c;
}
const inbox = async (u: { token: string }) => ((await call('GET', '/v1/inbox', undefined, u)).events ?? []) as Record<string, unknown>[];
const free = () => sql('DELETE FROM otp_requests');

describe('BAATLY Web', () => {
  it('links by QR: the login goes once, to the browser that showed the code', async () => {
    free();
    const a = await login('9844400001');
    const l = await call('POST', '/v1/web/link', { pub: K, device: 'Edge' });
    const claim = (secret: string) => call('POST', '/v1/web/claim', { id: l.id, secret });
    expect((await claim(l.secret)).ready).toBe(false);
    expect((await call('POST', '/v1/web/approve', { id: l.id, eph: K2, box: 'sealed' }, a)).status).toBe(200);
    expect((await call('POST', '/v1/web/approve', { id: l.id, eph: K2, box: 'other' }, a)).status).toBe(404);
    expect((await claim('wrong')).status).toBe(404);
    const c = await claim(l.secret);
    expect([c.user, c.eph, c.box]).toEqual([a.id, K2, 'sealed']);
    expect((await claim(l.secret)).status).toBe(404);
    expect((await call('GET', '/v1/me', undefined, c)).user.id).toBe(a.id);
    // The phone is still logged in.
    expect((await call('GET', '/v1/me/sessions', undefined, a)).sessions.map((s: { kind: string }) => s.kind).sort()).toEqual(['phone', 'web']);
  });

  it('links by number: only the phone with that number sees it, and nobody learns who is here', async () => {
    free();
    const [a, b] = [await login('9844400011'), await login('9844400012')];
    const ask = (number: string) => call('POST', '/v1/web/link', { pub: K, tag: K2, device: 'Chrome', countryCode: '+91', number });
    const [yes, no] = [await ask(a.number), await ask('9844400019')];
    expect([Object.keys(yes).sort(), yes.status]).toEqual([Object.keys(no).sort(), no.status]);
    const seen = (await call('GET', '/v1/web/links', undefined, a)).links;
    expect(seen).toEqual([{ id: yes.id, pub: K, tag: K2, device: 'Chrome' }]);
    expect((await call('GET', '/v1/web/links', undefined, b)).links).toEqual([]);
    for (const id of [yes.id, no.id]) expect((await call('POST', '/v1/web/approve', { id, eph: K2, box: 'x' }, b)).status).toBe(404);
    expect((await call('POST', '/v1/web/approve', { id: yes.id, eph: K2, box: 'x' }, a)).status).toBe(200);
    for (let i = 0; i < 4; i++) await ask(b.number);
    expect((await ask(b.number)).status).toBe(200);
    expect((await ask(b.number)).status).toBe(429);
  });

  it('gives phone and browser their own copy, and notifies the phone when only the browser is open', async () => {
    free();
    const [a, f] = [await login('9844400021'), await login('9844400022')];
    await call('PUT', '/v1/push/token', { token: 'web-test-phone-token-012345' }, a);
    await call('POST', '/v1/messages', { to: a.id, msgId: 'w-old', body: 'x' }, f);
    const w = await link(a);
    const s = await open(w);
    await call('POST', '/v1/messages', { to: a.id, msgId: 'w-1', body: 'x' }, f);
    await wait(1500);
    expect(s.got.some((e) => e.msgId === 'w-1')).toBe(true);
    const pushes = (await (await fetch('http://127.0.0.1:8796/pushes')).json()) as { token: string; data: Record<string, string> }[];
    expect(pushes.filter((x) => x.data.msgId === 'w-1').map((x) => x.token)).toEqual(['web-test-phone-token-012345']);
    const ids = async (u: { token: string }) => (await inbox(u)).filter((e) => e.type === 'msg').map((e) => e.msgId);
    expect([await ids(a), await ids(w)]).toEqual([['w-old', 'w-1'], ['w-1']]);
    await call('POST', '/v1/inbox/ack', { ids: (await inbox(w)).map((e) => e.id) }, w);
    expect([await ids(a), await ids(w)]).toEqual([['w-old', 'w-1'], []]);
    // Sent from the browser, and seen by the other side as from the same person.
    expect((await call('POST', '/v1/messages', { to: f.id, msgId: 'w-2', body: 'y' }, w)).status).toBe(200);
    expect((await inbox(f)).filter((e) => e.type === 'msg').map((e) => [e.from, e.msgId])).toEqual([[a.id, 'w-2']]);
    // Deleted for everyone before the browser had it.
    await call('POST', '/v1/messages', { to: a.id, msgId: 'w-3', body: 'x' }, f);
    await call('POST', '/v1/messages/recall', { msgId: 'w-3', to: [a.id] }, f);
    expect((await ids(w)).includes('w-3')).toBe(false);
    s.w.close();
  });

  it('counts as online only while its page is in front', async () => {
    free();
    const [a, f] = [await login('9844400031'), await login('9844400032')];
    await call('POST', '/v1/contacts/match', { numbers: ['+919844400032'] }, a);
    const s = await open(await link(a));
    const online = async () => (await call('GET', `/v1/users/${a.id}/presence`, undefined, f)).online;
    expect(await online()).toBe(false);
    s.w.send('{"type":"seen","on":true}');
    await wait(300);
    expect(await online()).toBe(true);
    s.w.send('{"type":"seen","on":false}');
    await wait(300);
    expect(await online()).toBe(false);
    s.w.close();
  });

  it('passes notes and history between my own devices only', async () => {
    free();
    const [a, b] = [await login('9844400041'), await login('9844400042')];
    expect((await call('POST', '/v1/self', { body: 'n0' }, a)).web).toBe(false);
    const put = (u: User) => fetch(`${B}/v1/web/sync/0?of=2`, { method: 'PUT', headers: { authorization: `Bearer ${u.token}` }, body: new Uint8Array([1, 2, 3]) });
    expect(((await (await put(a)).json()) as { web: boolean }).web).toBe(false);
    const w = await link(a);
    expect((await call('POST', '/v1/self', { body: 'to-web' }, a)).web).toBe(true);
    await call('POST', '/v1/self', { body: 'to-phone' }, w);
    const self = async (u: { token: string }) => (await inbox(u)).filter((e) => e.type === 'self').map((e) => e.body);
    expect([await self(a), await self(w)]).toEqual([['to-phone'], ['to-web']]);
    expect((await put(a)).status).toBe(200);
    expect((await inbox(w)).filter((e) => e.type === 'sync').map((e) => [e.n, e.of])).toEqual([[0, 2]]);
    const get = (u: { token: string }) => fetch(`${B}/v1/web/sync/0`, { headers: { authorization: `Bearer ${u.token}` } });
    expect([...new Uint8Array(await (await get(w)).arrayBuffer())]).toEqual([1, 2, 3]);
    expect((await get(b)).status).toBe(404);
    await call('DELETE', '/v1/web/sync/0', undefined, w);
    expect((await get(w)).status).toBe(404);
  });

  it('one browser at a time, and what matters needs the phone', async () => {
    free();
    const a = await login('9844400051');
    const w1 = await link(a, 'Office');
    const s1 = await open(w1);
    const w2 = await link(a, 'Home');
    await wait(300);
    expect(s1.closed()).toBe(true);
    expect((await call('GET', '/v1/me', undefined, w1)).status).toBe(401);
    for (const [m, p, body] of [
      ['DELETE', '/v1/me', undefined], ['PUT', '/v1/keys', { x25519: K }], ['DELETE', '/v1/me/two-step', undefined], ['PUT', '/v1/me/two-step', { pin: '111111' }],
      ['POST', '/v1/me/number/send', { countryCode: '+91', number: '9844400059' }], ['GET', '/v1/me/sessions', undefined], ['POST', '/v1/web/approve', {}], ['GET', '/v1/web/links', undefined],
      ['PUT', '/v1/push/token', { token: 'x'.repeat(30) }], ['POST', '/v1/auth/device/register', {}], ['PATCH', '/v1/groups/x', { name: 'x' }], ['PUT', '/v1/groups/x/members/y', { role: 'admin' }], ['PUT', '/v1/web/sync/0', undefined], ['POST', '/v1/contacts/match', { numbers: [] }], ['GET', '/v1/admin/metrics', undefined],
    ] as [string, string, unknown][]) {
      expect([p, (await call(m, p, body, w2)).error]).toEqual([p, 'PHONE_ONLY']);
    }
    // Logged out from the phone.
    const s2 = await open(w2);
    const id = (await call('GET', '/v1/me/sessions', undefined, a)).sessions.find((x: { kind: string }) => x.kind === 'web').id;
    await call('DELETE', `/v1/me/sessions/${id}`, undefined, a);
    await wait(300);
    expect([s2.closed(), s2.got.some((e) => e.type === 'signed_out')]).toEqual([true, true]);
    expect((await call('GET', '/v1/me', undefined, w2)).status).toBe(401);
    // Logging in on another phone ends the browser as well.
    const w3 = await link(a);
    free();
    const fresh = await login('9844400051');
    expect((await call('GET', '/v1/me', undefined, w3)).status).toBe(401);
    // The browser logs itself out: the phone hears it, and stays logged in.
    const w4 = await link(fresh);
    const ph = await open(fresh);
    await call('POST', '/v1/auth/logout', undefined, w4);
    await wait(300);
    expect(ph.got.some((e) => e.type === 'web_gone')).toBe(true);
    expect((await call('GET', '/v1/me', undefined, fresh)).status).toBe(200);
    expect(sql("SELECT COUNT(*) AS n FROM web_inbox WHERE to_user = '" + fresh.id + "'")[0].n).toBe(0);
    ph.w.close();
    free();
  });

  it('calls ring on the phone and in the browser; the first to answer has it, and the other has no say any more', async () => {
    free();
    const [a, b] = [await login('9844400071'), await login('9844400072')];
    await call('PUT', '/v1/push/token', { token: 'call-test-phone-token-01234' }, b);
    const w = await link(b);
    const [ph, br, from] = [await open(b), await open(w), await open(a)];
    const start = (id: string, u: { token: string } = a, to = b.id) => call('POST', '/v1/calls', { to, callId: id, offer: '{"sdp":"x"}' }, u);
    const sig = (id: string, action: string, u: { token: string }, data?: string) => call('POST', `/v1/calls/${id}/signal`, { action, data }, u);
    const calls = (l: Record<string, unknown>[], id: string) => l.filter((e) => e.type === 'call' && e.callId === id).map((e) => `${e.action}${e.how ? `:${e.how}` : ''}`);
    expect((await start('wc-1')).status).toBe(200);
    await wait(300);
    expect([calls(ph.got, 'wc-1'), calls(br.got, 'wc-1')]).toEqual([['offer'], ['offer']]);
    expect((await call('GET', '/v1/calls/ringing', undefined, w)).call).toMatchObject({ id: 'wc-1', caller: a.id, video: false });
    // Both say yes at once: one gets it.
    const both = await Promise.all([sig('wc-1', 'answer', w, 'W'), sig('wc-1', 'answer', b, 'P')]);
    expect(both.map((r) => r.status).sort()).toEqual([200, 409]);
    const [won, lost, lostLive] = both[0].status === 200 ? [w, b, ph] : [b, w, br];
    await wait(300);
    expect(from.got.filter((e) => e.action === 'answer')).toHaveLength(1);
    expect(calls(lostLive.got, 'wc-1')).toContain('taken:answer');
    // The one that lost stops ringing after 45 seconds, or hangs up: the call goes on.
    for (const x of ['end', 'reject', 'busy']) expect((await sig('wc-1', x, lost)).elsewhere).toBe(true);
    expect(sql("SELECT status FROM calls WHERE id = 'wc-1'")[0].status).toBe('answered');
    expect(from.got.some((e) => e.action === 'end' || e.action === 'reject')).toBe(false);
    await sig('wc-1', 'end', won);
    await wait(300);
    expect(calls(from.got, 'wc-1')).toContain('end');
    expect(calls(lostLive.got, 'wc-1')).toContain('over');
    // No in the browser: quiet on the phone, also when it only got a push.
    await start('wc-2');
    await sig('wc-2', 'reject', w);
    await wait(500);
    expect(calls(ph.got, 'wc-2')).toEqual(['offer', 'taken:reject', 'over']);
    const pushes = (await (await fetch('http://127.0.0.1:8796/pushes')).json()) as { data: Record<string, string> }[];
    expect(pushes.filter((x) => x.data.type === 'call_taken' && x.data.callId === 'wc-2').map((x) => x.data.how)).toEqual(['reject']);
    expect((await call('GET', '/v1/calls/ringing', undefined, w)).call).toBe(null);
    // Too late to answer.
    expect((await sig('wc-2', 'answer', b, 'P')).error).toBe('CALL_OVER');
    // From the browser: the phone of the one who called hears only that it is over.
    expect((await start('wc-3', w, a.id)).status).toBe(200);
    expect((await sig('wc-3', 'answer', a, 'A')).status).toBe(200);
    expect((await sig('wc-3', 'end', b)).elsewhere).toBe(true);
    await sig('wc-3', 'end', w);
    await wait(300);
    expect(calls(ph.got, 'wc-3')).toContain('over');
    expect((await call('GET', '/v1/calls/recent', undefined, w)).calls.map((c: { id: string }) => c.id).sort()).toEqual(['wc-1', 'wc-2', 'wc-3']);
    expect((await call('GET', '/v1/calls/ice', undefined, w)).iceServers.length).toBeGreaterThan(0);
    for (const x of [ph, br, from]) x.w.close();
    free();
  });

  it('a browser and the desktop app side by side: each gets its own copy, history goes to the right one', async () => {
    free();
    const [a, f] = [await login('9844400081'), await login('9844400082')];
    const ph = await open(a);
    const w = await link(a);
    const d = await link(a, 'BAATLY for Windows', 'desktop');
    const sessions = (await call('GET', '/v1/me/sessions', undefined, a)).sessions.filter((s: { kind: string }) => s.kind === 'web') as { id: string; spot: string }[];
    expect(sessions.map((s) => s.spot).sort()).toEqual(['browser', 'desktop']);
    const sid = Object.fromEntries(sessions.map((s) => [s.spot, s.id]));
    expect(ph.got.filter((e) => e.type === 'web_linked').map((e) => [e.session, e.spot])).toEqual([[sid.browser, 'browser'], [sid.desktop, 'desktop']]);
    const [sw, sd] = [await open(w), await open(d)];
    await call('POST', '/v1/messages', { to: a.id, msgId: 'tw-1', body: 'x' }, f);
    await wait(500);
    const has = async (u: { token: string }) => (await inbox(u)).map((e) => e.msgId ?? e.body ?? `sync${e.n}`);
    expect([await has(a), await has(w), await has(d)]).toEqual([['tw-1'], ['tw-1'], ['tw-1']]);
    await call('POST', '/v1/inbox/ack', { ids: (await inbox(w)).map((e) => e.id) }, w);
    expect([await has(w), await has(d)]).toEqual([[], ['tw-1']]);
    // Done on one computer: the phone and the other one hear of it.
    await call('POST', '/v1/self', { body: 'from-desktop' }, d);
    await wait(400);
    expect([await has(a), await has(w), await has(d)]).toEqual([['tw-1', 'from-desktop'], ['from-desktop'], ['tw-1']]);
    expect([ph, sw, sd].map((s) => s.got.filter((e) => e.type === 'self').length)).toEqual([1, 1, 0]);
    // History: to the one it is for. A phone that doesn't say: the newest.
    const put = (n: number, to?: string) => fetch(`${B}/v1/web/sync/${n}?of=2${to ? `&to=${to}` : ''}`, { method: 'PUT', headers: { authorization: `Bearer ${a.token}` }, body: new Uint8Array([n]) }).then((r) => r.json());
    expect(await put(0, sid.browser)).toMatchObject({ web: true });
    expect(await put(1)).toMatchObject({ web: true });
    expect(await put(0, 'gone')).toMatchObject({ web: false });
    expect([(await has(w)).at(-1), (await has(d)).at(-1)]).toEqual(['sync0', 'sync1']);
    const get = (n: number, u: { token: string }) => fetch(`${B}/v1/web/sync/${n}`, { headers: { authorization: `Bearer ${u.token}` } }).then((r) => r.status);
    expect([await get(0, w), await get(0, d), await get(1, w), await get(1, d)]).toEqual([200, 404, 404, 200]);
    // A call: three ring, one takes it, the other two hear so.
    await call('POST', '/v1/calls', { to: a.id, callId: 'tw-c', offer: '{}' }, f);
    expect((await call('POST', '/v1/calls/tw-c/signal', { action: 'answer', data: 'x' }, d)).status).toBe(200);
    expect((await call('POST', '/v1/calls/tw-c/signal', { action: 'answer', data: 'x' }, w)).error).toBe('TAKEN');
    expect((await call('POST', '/v1/calls/tw-c/signal', { action: 'end' }, w)).elsewhere).toBe(true);
    await wait(300);
    expect([ph, sw, sd].map((s) => s.got.filter((e) => e.action === 'taken').length)).toEqual([1, 1, 0]);
    // A new browser takes the place of the old one, not of the desktop app.
    const w2 = await link(a, 'Edge');
    await wait(300);
    expect([sw.closed(), sd.closed()]).toEqual([true, false]);
    // One logs out: the phone hears which one, and the other goes on.
    await call('POST', '/v1/auth/logout', undefined, w2);
    await wait(300);
    expect(ph.got.filter((e) => e.type === 'web_gone')).toHaveLength(1);
    expect((await call('GET', '/v1/me', undefined, d)).status).toBe(200);
    expect(sql("SELECT DISTINCT sid FROM web_inbox WHERE to_user = '" + a.id + "'").map((x) => x.sid)).toEqual([sid.desktop]);
    for (const x of [ph, sd]) x.w.close();
    free();
  });

  it('from a computer: new people, groups, blocking, my name; never my username or my contacts', async () => {
    free();
    const [a, f] = [await login('9844400091', 'Asha'), await login('9844400092', 'Farid')];
    await call('PATCH', '/v1/me', { name: 'Asha', username: 'asha.web91' }, a);
    await call('POST', '/v1/contacts/match', { numbers: ['+919844400092'] }, a);
    const w = await link(a);
    expect((await call('POST', '/v1/web/person', { countryCode: '+91', number: '98444 00092' }, w)).id).toBe(f.id);
    expect((await call('POST', '/v1/web/person', { countryCode: '+91', number: '9844400099' }, w)).error).toBe('USER_NOT_FOUND');
    expect(sql(`SELECT contact_id FROM user_contacts WHERE user_id = '${a.id}'`).map((x) => x.contact_id)).toEqual([f.id]);
    const g = (await call('POST', '/v1/groups', { name: 'Web group', members: [f.id] }, w)).group;
    expect(g.members).toHaveLength(2);
    expect((await call('PATCH', '/v1/me', { name: 'Asha K', about: 'Hi', username: 'stolen' }, w)).user).toMatchObject({ name: 'Asha K', about: 'Hi', username: 'asha.web91' });
    expect((await call('PUT', `/v1/blocks/${f.id}`, undefined, w)).status).toBe(200);
    await call('POST', '/v1/messages', { to: f.id, msgId: 'bl-1', body: 'x' }, w);
    expect((await inbox(f)).some((e) => e.msgId === 'bl-1')).toBe(false);
    expect((await call('DELETE', `/v1/blocks/${f.id}`, undefined, w)).status).toBe(200);
    expect((await call('PUT', '/v1/me/privacy', { privacy: { lastSeen: { m: 3 } } }, w)).privacy.lastSeen.m).toBe(3);
    expect((await call('DELETE', `/v1/groups/${g.id}/members/${a.id}`, undefined, w)).status).toBe(200);
    free();
  });

  it('from a computer: status, channels and communities, with the same limits as on the phone', async () => {
    free();
    const [a, f] = [await login('9844400093', 'Asha'), await login('9844400094', 'Farid')];
    const w = await link(a);
    const ph = await open(a);
    const id = (await call('POST', '/v1/status', { body: K, keys: { [a.id]: K, [f.id]: K } }, w)).id;
    expect(id).toBeTruthy();
    await wait(300);
    expect(ph.got.some((x) => x.type === 'status' && x.id === id)).toBe(true);
    expect((await call('GET', '/v1/status/feed', undefined, f)).statuses.map((x: { id: string }) => x.id)).toContain(id);
    // Nobody deletes the status, the channel or the posts of someone else.
    const theirs = (await call('POST', '/v1/status', { body: K, keys: { [f.id]: K, [a.id]: K } }, f)).id;
    expect((await call('DELETE', `/v1/status/${theirs}`, undefined, w)).status).toBeGreaterThanOrEqual(400);
    const ch = (await call('POST', '/v1/channels', { name: 'Farid talks', topic: 'news' }, f)).channel.id;
    expect((await call('POST', `/v1/channels/${ch}/follow`, {}, w)).status).toBe(200);
    expect((await call('POST', `/v1/channels/${ch}/posts`, { text: 'not mine' }, w)).status).toBeGreaterThanOrEqual(400);
    expect((await call('DELETE', `/v1/channels/${ch}`, undefined, w)).status).toBeGreaterThanOrEqual(400);
    expect((await call('GET', '/v1/communities', undefined, w)).status).toBe(200);
    expect((await call('DELETE', `/v1/status/${id}`, undefined, w)).status).toBe(200);
    await wait(300);
    expect(ph.got.some((x) => x.type === 'status' && x.id === id && x.deleted)).toBe(true);
    ph.w.close();
    free();
  });

  it('a video status: the film goes with the status', async () => {
    const [a, f] = [await login('9844400095', 'Asha'), await login('9844400096', 'Farid')];
    const w = await link(a);
    const up = async (u: { token: string }) => ((await (await fetch(`${B}/v1/media`, { method: 'POST', headers: { authorization: `Bearer ${u.token}` }, body: 'locked film' })).json()) as { id: string }).id;
    const got = (id: string) => fetch(`${B}/v1/media/${id}`, { headers: { authorization: `Bearer ${f.token}` } }).then((r) => r.text().then(() => r.status));
    const [mine, theirs] = [await up(w), await up(f)];
    const keys = { [a.id]: K, [f.id]: K };
    // Never someone else's file: deleting my status would delete it.
    expect((await call('POST', '/v1/status', { body: K, keys, media: theirs }, w)).error).toBe('BAD_MEDIA');
    const id = (await call('POST', '/v1/status', { body: K, keys, media: mine }, w)).id;
    expect(await got(mine)).toBe(200);
    expect((await call('DELETE', `/v1/status/${id}`, undefined, a)).status).toBe(200);
    expect([await got(mine), await got(theirs)]).toEqual([404, 200]);
    free();
  });

  it('a group call: both of my devices ring, one takes it, others can be added', async () => {
    const [a, f, g] = [await login('9844400097', 'Asha'), await login('9844400098', 'Farid'), await login('9844400099', 'Gita')];
    const gid = (await call('POST', '/v1/groups', { name: 'Call', members: [f.id] }, a)).group.id;
    const w = await link(f), [ph, web, far, out] = [await open(f), await open(w), await open(a), await open(g)];
    const of = (x: typeof ph, action: string) => x.got.filter((e) => e.type === 'gcall' && e.action === action);
    const act = (what: string, u: { token: string }, body: object = {}) => call('POST', `/v1/gcalls/grp-dev1/${what}`, body, u);
    await call('POST', '/v1/gcalls', { groupId: gid, callId: 'grp-dev1', video: true, people: [f.id] }, a);
    await act('join', a, { alive: true });
    await wait(300);
    expect([of(ph, 'ring').length, of(web, 'ring').length]).toEqual([1, 1]);
    expect((await act('join', w, { alive: true })).people).toEqual([a.id]);
    await wait(300);
    expect(of(ph, 'taken')[0]).toMatchObject({ by: 'web', how: 'answer' });
    expect(of(web, 'taken')).toEqual([]);
    // The phone, which isn't in it, can't end it for the computer.
    expect((await act('leave', f)).elsewhere).toBe(true);
    expect((await act('alive', w)).ended).toBe(false);
    expect((await act('alive', f)).ended).toBe(true);
    // Someone who isn't in the group comes in; whoever isn't in the call can't bring anyone.
    expect((await act('add', g, { people: [a.id] })).status).toBe(404);
    expect((await act('add', w, { people: [g.id] })).people).toEqual([g.id]);
    await wait(300);
    expect(of(out, 'ring')[0]).toMatchObject({ groupId: 'adhoc:grp-dev1', video: true });
    await act('decline', g);
    await wait(300);
    expect(of(far, 'declined')[0]).toMatchObject({ from: g.id });
    expect((await act('join', g, { alive: true })).people.sort()).toEqual([a.id, f.id].sort());
    expect((await act('add', w, { people: ['x', 'y'] })).error).toBe('CALL_FULL');
    await act('signal', w, { to: g.id, kind: 'react', data: '\u2764\ufe0f' });
    expect((await act('signal', w, { to: g.id, kind: 'react', data: 'x'.repeat(17) })).status).toBe(400);
    await wait(300);
    expect(of(out, 'react')[0]).toMatchObject({ from: f.id, data: '\u2764\ufe0f' });
    // Being in this call opens nothing of the group.
    expect((await call('GET', `/v1/groups/${gid}`, undefined, g)).status).toBeGreaterThanOrEqual(400);
    // The phone takes it over from the computer.
    await act('join', f, { alive: true });
    await wait(300);
    expect(of(web, 'taken')[0]).toMatchObject({ by: 'phone' });
    for (const x of [ph, web, far, out]) x.w.close();
    free();
  });

  it('invite links from a computer: only an admin', async () => {
    const [a, f] = [await login('9844400101', 'Asha'), await login('9844400102', 'Farid')];
    const gid = (await call('POST', '/v1/groups', { name: 'L', members: [f.id] }, a)).group.id;
    const [w, x] = [await link(a), await link(f)];
    const { links } = await call('POST', `/v1/groups/${gid}/links`, {}, w);
    expect(links).toHaveLength(1);
    expect((await call('GET', `/v1/groups/${gid}/links`, undefined, x)).status).toBe(403);
    expect((await call('DELETE', `/v1/groups/${gid}/links/${links[0].code}`, undefined, w)).links[0].off).toBe(1);
    free();
  });
});
