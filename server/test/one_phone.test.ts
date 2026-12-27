import { describe, expect, it } from 'vitest';
import { call, login, User, wait } from './helpers';

const socket = async (u: User) => {
  const w = new WebSocket('ws://127.0.0.1:8799/v1/ws', { headers: { authorization: `Bearer ${u.token}` } } as never);
  const got: string[] = [];
  w.onmessage = (e) => got.push(String(e.data));
  await new Promise((r, x) => ((w.onopen = r), (w.onerror = x)));
  return { w, got, closed: () => w.readyState >= 2 };
};
const pushedTo = async (msgId: string) =>
  ((await (await fetch('http://127.0.0.1:8796/pushes')).json()) as { token: string; data: Record<string, string> }[]).filter((x) => x.data.msgId === msgId).map((x) => x.token);

describe('one phone per number', () => {
  it('logging in on a new phone ends everything on the old one', async () => {
    const [old, friend] = [await login('9822200001'), await login('9822200002')];
    await call('PUT', '/v1/push/token', { token: 'old-phone-token-0123456789' }, old);
    const s = await socket(old);
    const fresh = await login('9822200001');
    expect(fresh.id).toBe(old.id);
    await wait(300);
    expect(s.got.map((x) => JSON.parse(x).type)).toContain('signed_out');
    expect(s.closed()).toBe(true);
    // The old phone can neither read, nor put its own key back.
    expect((await call('GET', '/v1/inbox', undefined, old)).status).toBe(401);
    expect((await call('PUT', '/v1/keys', { x25519: 'A'.repeat(43) }, old)).status).toBe(401);
    await call('PUT', '/v1/push/token', { token: 'new-phone-token-0123456789' }, fresh);
    await call('POST', '/v1/messages', { to: old.id, msgId: 'op-1', body: 'x' }, friend);
    await wait(1200);
    expect(await pushedTo('op-1')).toEqual(['new-phone-token-0123456789']);
    expect((await call('GET', '/v1/me/sessions', undefined, fresh)).sessions).toHaveLength(1);
  });

  it('"Log out this device" stops its messages at once, and nobody else', async () => {
    const [a, b] = [await login('9822200003'), await login('9822200004')];
    await call('PUT', '/v1/push/token', { token: 'lost-phone-token-0123456789' }, a);
    const [sa, sb] = [await socket(a), await socket(b)];
    const [{ id }] = (await call('GET', '/v1/me/sessions', undefined, a)).sessions;
    // Someone else can't do it.
    await call('DELETE', `/v1/me/sessions/${id}`, undefined, b);
    await wait(200);
    expect(sa.closed()).toBe(false);
    expect((await call('GET', '/v1/me', undefined, a)).status).toBe(200);
    await call('DELETE', `/v1/me/sessions/${id}`, undefined, a);
    await wait(300);
    expect(sa.closed()).toBe(true);
    expect(sb.closed()).toBe(false);
    await call('POST', '/v1/messages', { to: a.id, msgId: 'op-2', body: 'x' }, b);
    await wait(1200);
    expect(await pushedTo('op-2')).toEqual([]);
    expect(sa.got.some((x) => x.includes('op-2'))).toBe(false);
    sb.w.close();
  });

  it('refuses message ids that could be used as a path', async () => {
    const [a, b] = [await login('9822200005'), await login('9822200006')];
    for (const msgId of ['../chats_x', 'a/b', 'a.b', '', 'x'.repeat(65), 'a b']) {
      expect([msgId, (await call('POST', '/v1/messages', { to: b.id, msgId, body: 'x' }, a)).status]).toEqual([msgId, 400]);
      expect([msgId, (await call('POST', '/v1/messages?q=1', { to: b.id, msgId, body: 'x' }, a)).status]).toEqual([msgId, 400]);
    }
    const g = (await call('POST', '/v1/groups', { name: 'G', members: [b.id] }, a)).group;
    expect((await call('POST', `/v1/groups/${g.id}/messages`, { msgId: '../x', bodies: { [b.id]: 'x' } }, a)).status).toBe(400);
    expect((await call('POST', `/v1/groups/${g.id}/messages`, { msgId: 'ok_-1', bodies: { [b.id]: 'x' } }, a)).status).toBe(200);
  });
});
