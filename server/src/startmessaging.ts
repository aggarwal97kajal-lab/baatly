import { log } from './log';
import { Env, HttpError, fetchT } from './util';
import type { OtpResult } from './otp';

/**
 * StartMessaging: SMS codes to Indian numbers. They make the code, send it and check it; we never see it.
 * Docs: https://startmessaging.com/docs/sms/send-sms
 * A code lives 5 minutes, allows 3 tries and works once. At most 3 codes to one number in 5 minutes.
 */
const BASE = 'https://api.startmessaging.com';

type Reply = {
  data?: { requestId?: string; verified?: boolean; phoneNumber?: string };
  error?: { code?: string; message?: string };
};

export const smReady = (env: Env) => Boolean(env.STARTMESSAGING_KEY?.trim());

async function ask(env: Env, path: string, body: unknown, once?: string) {
  const r = await fetchT(
    `${env.STARTMESSAGING_BASE ?? BASE}${path}`,
    {
      method: 'POST',
      headers: { 'content-type': 'application/json', 'x-api-key': env.STARTMESSAGING_KEY!.trim(), ...(once ? { 'x-idempotency-key': once } : {}) },
      body: JSON.stringify(body),
    },
    8000,
  );
  const j = (await r.json().catch(() => ({}))) as Reply;
  return { status: r.status, code: String(j.error?.code ?? ''), why: String(j.error?.message ?? '').replace(/\d{6,}/g, '***').slice(0, 120), data: j.data };
}

/** Returns their id for this code. */
export async function smSend(env: Env, phone: string): Promise<string> {
  // The same key on a second try: they never send (or charge) twice for it.
  const once = crypto.randomUUID();
  let r: Awaited<ReturnType<typeof ask>> | null = null;
  for (let i = 0; i < 2; i++) {
    r = await ask(env, '/otp/send', { phoneNumber: phone }, once).catch(() => null);
    if (r && r.status < 500 && r.code !== 'IDEMPOTENCY_IN_PROGRESS') break;
  }
  if (r?.data?.requestId && r.status < 300) return r.data.requestId;
  if (r?.status === 400 && r.code === 'RATE_LIMIT_EXCEEDED') throw new HttpError(429, 'OTP_LIMIT_REACHED', 'Too many codes requested. Please try again in 5 minutes.');
  if (r?.code === 'VALIDATION_ERROR') throw new HttpError(400, 'INVALID_PHONE', 'Enter a valid mobile number');
  const code = r?.code || 'NO_ANSWER';
  log.error('sms not sent', { company: 'startmessaging', http: r?.status ?? 0, code, why: r?.why ?? '' });
  throw new HttpError(502, 'OTP_SEND_FAILED', `We couldn't send the SMS right now. Please try again in a few minutes. (SMS ${r?.status ?? 0}/${code})`);
}

export async function smCheck(env: Env, id: string, phone: string, code: string): Promise<OtpResult> {
  const r = await ask(env, '/otp/verify', { requestId: id, otpCode: code });
  if (r.status === 200 && r.data?.verified === true) {
    // Their answer must be about this very number.
    if (!r.data.phoneNumber || r.data.phoneNumber.replace(/\D/g, '') === phone.replace(/\D/g, '')) return 'ok';
    log.error('sms code belongs to another number');
    return 'wrong';
  }
  if (r.code === 'OTP_INVALID' || r.code === 'VALIDATION_ERROR') return 'wrong';
  if (r.code === 'OTP_ATTEMPTS_EXCEEDED') throw new HttpError(429, 'TOO_MANY_ATTEMPTS', 'Too many wrong attempts. Request a new code.');
  // Used before: not proof of anything now.
  if (r.code === 'OTP_EXPIRED' || r.code === 'OTP_ALREADY_VERIFIED' || r.code === 'NOT_FOUND') return 'expired';
  log.error('sms code not checked', { company: 'startmessaging', http: r.status, code: r.code, why: r.why });
  throw new HttpError(502, 'OTP_CHECK_FAILED', "We couldn't check the code right now. Please try again.");
}
