import { createServer, Server } from 'node:http';
import { afterAll, beforeAll, beforeEach, describe, expect, it } from 'vitest';
import { checkOtp, otpBy, sendOtp } from '../src/otp';
import type { Env } from '../src/util';

const ID = '11111111-2222-3333-4444-555555555555';
let srv: Server;
let answers: [number, object][] = [];
let asked: { url: string; key: string; once: string; body: Record<string, string> }[] = [];
const env = { STARTMESSAGING_KEY: ' sm_live_test ', STARTMESSAGING_BASE: 'http://127.0.0.1:8794' } as unknown as Env;
const err = (code: string) => ({ success: false, error: { code, message: 'x 9876543210' } });

beforeAll(() => {
  srv = createServer(async (q, r) => {
    let b = '';
    for await (const x of q) b += x;
    asked.push({ url: q.url!, key: String(q.headers['x-api-key']), once: String(q.headers['x-idempotency-key'] ?? ''), body: JSON.parse(b) });
    const [status, body] = answers.shift() ?? [500, {}];
    r.writeHead(status, { 'content-type': 'application/json' }).end(JSON.stringify(body));
  }).listen(8794);
});
afterAll(() => srv.close());
beforeEach(() => {
  answers = [];
  asked = [];
});

describe('StartMessaging', () => {
  it('sends and checks a code', async () => {
    answers = [[201, { success: true, requestId: 'their-call', data: { requestId: ID, status: 'sent' } }], [200, { data: { verified: true, phoneNumber: '+919876543210' } }]];
    const ref = await sendOtp(env, '+919876543210');
    expect(ref).toBe(`sm:${ID}`);
    expect(await checkOtp(env, ref, '+919876543210', '123456')).toBe('ok');
    expect(asked.map((x) => [x.url, x.key, x.body])).toEqual([
      ['/otp/send', 'sm_live_test', { phoneNumber: '+919876543210' }],
      ['/otp/verify', 'sm_live_test', { requestId: ID, otpCode: '123456' }],
    ]);
    expect(otpBy(env)).toBe('startmessaging');
  });

  it('tries again with the same key, so nobody gets two', async () => {
    answers = [[500, {}], [201, { data: { requestId: ID } }]];
    await sendOtp(env, '+919876543210');
    expect(asked[0].once).toMatch(/^[0-9a-f-]{36}$/);
    expect(asked[1].once).toBe(asked[0].once);
  });

  it('says what is wrong, without the number', async () => {
    const send = async (status: number, code: string) => {
      answers = [[status, err(code)], [status, err(code)]];
      return sendOtp(env, '+919876543210').then(() => null, (e) => [e.status, e.code, e.message]);
    };
    expect(await send(400, 'INSUFFICIENT_BALANCE')).toEqual([502, 'OTP_SEND_FAILED', expect.stringContaining('(SMS 400/INSUFFICIENT_BALANCE)')]);
    expect((await send(403, 'FORBIDDEN'))![2]).not.toContain('9876543210');
    expect((await send(400, 'RATE_LIMIT_EXCEEDED'))!.slice(0, 2)).toEqual([429, 'OTP_LIMIT_REACHED']);
    expect(await sendOtp(env, '+14155550123').catch((e) => e.code)).toBe('COUNTRY_NOT_SERVED');
    expect(asked.some((x) => x.body.phoneNumber === '+14155550123')).toBe(false);
  });

  it('lets nobody in on anything but a right answer', async () => {
    const check = async (status: number, body: object) => {
      answers = [[status, body]];
      return checkOtp(env, `sm:${ID}`, '+919876543210', '123456').catch((e) => e.code);
    };
    expect(await check(400, err('OTP_INVALID'))).toBe('wrong');
    expect(await check(400, err('OTP_ATTEMPTS_EXCEEDED'))).toBe('TOO_MANY_ATTEMPTS');
    expect(await check(410, err('OTP_EXPIRED'))).toBe('expired');
    expect(await check(409, err('OTP_ALREADY_VERIFIED'))).toBe('expired');
    expect(await check(404, err('NOT_FOUND'))).toBe('expired');
    expect(await check(200, { data: { verified: false } })).toBe('OTP_CHECK_FAILED');
    expect(await check(200, { data: { verified: true, phoneNumber: '+919999999999' } })).toBe('wrong');
    expect(await check(500, {})).toBe('OTP_CHECK_FAILED');
  });
});
