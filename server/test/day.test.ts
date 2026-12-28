import { beforeAll, describe, expect, it } from 'vitest';
import { inSlot } from '../src/day';
import { call, login, sql, wait, type User } from './helpers';

let a: User, b: User;
beforeAll(async () => {
  sql('DELETE FROM otp_requests');
  [a, b] = [await login('9815000001'), await login('9815000002')];
  sql('DELETE FROM otp_requests');
});
const pic = (x: string) => x.repeat(200);
const seen = async () => ((await call('GET', `/v1/users/${a.id}/photo`, undefined, b)).photo as string | undefined)?.[0];
const ver = async () => (await call('GET', `/v1/users/${a.id}`, undefined, b)).user.photo_ver as number;

describe('dynamic profile', () => {
  it('knows which time belongs to which part, also over midnight', () => {
    const night = { from_min: 1320, to_min: 360 };
    expect([1319, 1320, 1439, 0, 359, 360].map((m) => inSlot(night, m))).toEqual([false, true, true, true, true, false]);
    expect([359, 360, 539, 540].map((m) => inSlot({ from_min: 360, to_min: 540 }, m))).toEqual([false, true, true, false]);
  });

  it('shows the photo of the hour, keeps the usual one, and gives it back', async () => {
    await call('PUT', '/v1/me/photo', { photo: pic('u') }, a);
    expect(await seen()).toBe('u');
    const v1 = await ver();
    const now = Math.floor(Date.now() / 60_000) % 1440;
    const at = (d: number) => (now + d + 1440) % 1440;
    expect((await call('PUT', '/v1/me/day/0', { from: at(-10), to: at(-10), photo: pic('m') }, a)).error).toBe('BAD_TIME');
    await call('PUT', '/v1/me/day/0', { from: at(-10), to: at(60), photo: pic('m') }, a);
    await call('PUT', '/v1/me/day/1', { from: at(60), to: at(120), photo: pic('w') }, a);
    expect(await seen()).toBe('u'); // not on yet
    const d = await call('PUT', '/v1/me/day', { on: true, offset: 0 }, a);
    expect([d.on, d.shown, d.slots.length]).toEqual([true, 0, 2]);
    expect(await seen()).toBe('m');
    expect(await ver()).toBeGreaterThan(v1);
    // My own phone still has my usual one, and a new usual one waits.
    expect((await call('GET', `/v1/users/${a.id}/photo`, undefined, a)).photo[0]).toBe('u');
    expect((await call('PUT', '/v1/me/photo', { photo: pic('n') }, a)).later).toBe(true);
    expect(await seen()).toBe('m');
    // Another picture for the part that is on show.
    const v2 = await ver();
    await call('PUT', '/v1/me/day/0', { from: at(-10), to: at(60), photo: pic('k') }, a);
    expect(await seen()).toBe('k');
    expect(await ver()).toBeGreaterThan(v2);
    // Somewhere else in the world it is an hour and a half later.
    await call('PUT', '/v1/me/day', { on: true, offset: 90 }, a);
    expect(await seen()).toBe('w');
    await call('PUT', '/v1/me/day', { on: true, offset: 300 }, a);
    expect(await seen()).toBe('n'); // no part fits
    await call('PUT', '/v1/me/day', { on: true, offset: 0 }, a);
    await call('PUT', '/v1/me/day', { on: false, offset: 0 }, a);
    expect(await seen()).toBe('n');
    expect((await call('GET', '/v1/me/day/1/photo', undefined, a)).photo[0]).toBe('w');
  });

  it('changes by itself, with nobody there', async () => {
    const ms = Date.now();
    const s = 60 - (Math.floor(ms / 1000) % 60);
    if (s < 6) await wait(s * 1000 + 500); // not right before the minute turns
    const next = (Math.floor(Date.now() / 60_000) + 1) % 1440;
    await call('PUT', '/v1/me/day/1', { from: next, to: (next + 5) % 1440 }, a);
    await call('DELETE', '/v1/me/day/0', undefined, a);
    await call('PUT', '/v1/me/day', { on: true, offset: 0 }, a);
    expect(await seen()).toBe('n');
    await wait(60_000 - (Date.now() % 60_000) + 3500);
    expect(await seen()).toBe('w');
  }, 90_000);
});
