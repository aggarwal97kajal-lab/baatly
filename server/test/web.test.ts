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
async function link(u: User, device = 'Chrome on Windows'): Promise<Web> {
  const l = await call('POST', '/v1/web/link', { pub: K, device });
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
      ['DELETE', '/v1/me', undefined], ['PATCH', '/v1/me', { name: 'x' }], ['PUT', '/v1/keys', { x25519: K }], ['DELETE', '/v1/me/two-step', undefined], ['PUT', '/v1/me/two-step', { pin: '111111' }],
      ['POST', '/v1/me/number/send', { countryCode: '+91', number: '9844400059' }], ['GET', '/v1/me/sessions', undefined], ['POST', '/v1/web/approve', {}], ['GET', '/v1/web/links', undefined],
      ['PUT', '/v1/push/token', { token: 'x'.repeat(30) }], ['POST', '/v1/auth/device/register', {}], ['POST', '/v1/groups', { name: 'x', members: [] }], ['PUT', '/v1/web/sync/0', undefined], ['POST', '/v1/contacts/match', { numbers: [] }], ['GET', '/v1/admin/metrics', undefined],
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
});
