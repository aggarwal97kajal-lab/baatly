import { beforeAll, describe, expect, it } from 'vitest';
import { topicOf } from '../src/topics';
import { call, login, sql, type User } from './helpers';

let a: User, b: User, c: User, d: User;
beforeAll(async () => {
  sql('DELETE FROM otp_requests');
  [a, b, c, d] = [await login('9816000001'), await login('9816000002'), await login('9816000003'), await login('9816000004')];
  sql('DELETE FROM otp_requests');
});

describe('private welcome', () => {
  it('is seen by who joins, once, and by nobody else', async () => {
    const gid = (await call('POST', '/v1/groups', { name: 'W', members: [b.id] }, a)).group.id;
    const w = (u: User) => call('GET', `/v1/groups/${gid}/welcome`, undefined, u);
    const put = (x: object, u = a) => call('PUT', `/v1/groups/${gid}/welcome`, x, u);
    expect((await put({ on: true, text: 'Hi' }, b)).error).toBe('ADMIN_ONLY');
    expect((await put({ on: true, text: '  ' })).error).toBe('EMPTY');
    await put({ on: true, text: ' Read the rules ', about: false });
    expect(await w(b)).toMatchObject({ due: false });
    expect((await w(b)).message).toBeUndefined();
    await call('POST', `/v1/groups/${gid}/members`, { add: [c.id] }, a);
    expect(await w(c)).toMatchObject({ due: true, message: 'Read the rules', about: false });
    const code = (await call('POST', `/v1/groups/${gid}/links`, {}, a)).links[0].code;
    await call('POST', `/v1/join/${code}`, {}, d);
    expect((await w(d)).due).toBe(true);
    expect((await w(d)).due).toBe(true); // until their phone says it has it
    await call('DELETE', `/v1/groups/${gid}/welcome`, undefined, d);
    expect(await w(d)).toMatchObject({ due: false });
    expect(await w(a)).toMatchObject({ due: false, on: true, message: 'Read the rules' });
    // The group's details don't give it away either.
    expect(JSON.stringify(await call('GET', `/v1/groups/${gid}`, undefined, b))).not.toContain('Read the rules');
    await put({ on: false, text: 'Read the rules' });
    expect((await w(c)).due).toBe(false);
  });
});

describe('similar channels', () => {
  it('knows topics by whole words', () => {
    expect(topicOf('Pahad Diaries', 'Mountain trips')).toBe('travel');
    expect(topicOf('Dilli ka Khana')).toBe('food');
    expect(topicOf('Program')).toBe(''); // not "ram"
    expect(topicOf('constructor')).toBe('');
  });

  it('puts what the followers also follow first, then the topic, never what I have', async () => {
    const make = async (name: string, u: User, topic?: string) => (await call('POST', '/v1/channels', { name, topic }, u)).channel.id as string;
    const follow = (id: string, u: User) => call('POST', `/v1/channels/${id}/follow`, {}, u);
    const pahad = await make('Pahad Diaries', d);
    const goa = await make('Goa on a budget', d);
    const tax = await make('Zq Tax tips', d);
    const odd = await make('Zq Something', d, 'nonsense');
    await follow(pahad, a);
    await follow(pahad, b);
    await follow(tax, b);
    const of = (await call('GET', `/v1/channels/similar?of=${pahad}`, undefined, a)).channels as { id: string; topic: string }[];
    const ids = of.map((x) => x.id);
    expect(ids).toContain(goa);
    expect(ids).toContain(tax);
    expect(ids).not.toContain(pahad);
    const mine = await call('GET', '/v1/channels/similar', undefined, a);
    expect(mine.because).toEqual(['Pahad Diaries']);
    expect(mine.channels.some((x: { id: string }) => x.id === pahad)).toBe(false);
    const biz = (await call('GET', '/v1/channels/similar?topic=business', undefined, a)).channels as { id: string; topic: string }[];
    expect(biz.map((x) => x.id)).toContain(tax);
    expect(biz.every((x) => x.topic === 'business')).toBe(true);
    // Someone who follows nothing still sees something.
    expect((await call('GET', '/v1/channels/similar', undefined, c)).channels.length).toBeGreaterThan(0);
    expect(odd).toBeTruthy();
  });
});
