import { log } from './log';
import { smCheck, smReady, smSend } from './startmessaging';
import { Env, HttpError, fetchT } from './util';

/**
 * Message Central VerifyNow (v3) client.
 * Docs: https://www.messagecentral.com/product/verify-now/api-india
 *  1. GET  /auth/v1/authentication/token?customerId&key=<base64 password>&scope=NEW
 *  2. POST /verification/v3/send?countryCode&customerId&flowType=SMS&mobileNumber&otpLength
 *  3. GET  /verification/v3/validateOtp?verificationId&code      (header: authToken)
 * Message Central generates, delivers and checks the OTP — we never see or store it.
 */
const BASE = 'https://cpaas.messagecentral.com';

let cachedToken: { token: string; at: number } | null = null;

export function otpConfigured(env: Env): boolean {
  return smReady(env) || mcReady(env);
}

const mcReady = (env: Env) => Boolean(env.MC_CUSTOMER_ID && env.MC_PASSWORD);

/** Which company sends the codes, for the health check. */
export const otpBy = (env: Env) => (smReady(env) ? 'startmessaging' : mcReady(env) ? 'messagecentral' : demoMode(env) ? 'demo' : 'not-configured');

export function demoMode(env: Env): boolean {
  // Demo only when the provider is NOT configured and explicitly allowed.
  return !otpConfigured(env) && env.DEMO_OTP === 'true';
}

async function token(env: Env): Promise<string> {
  if (cachedToken && Date.now() - cachedToken.at < 20 * 60 * 1000) return cachedToken.token;
  const key = btoa(env.MC_PASSWORD!);
  const url = `${BASE}/auth/v1/authentication/token?customerId=${encodeURIComponent(env.MC_CUSTOMER_ID!)}&key=${encodeURIComponent(key)}&scope=NEW&country=91`;
  const r = await fetchT(url, { headers: { accept: '*/*' } }, 10000);
  const body = (await r.json().catch(() => ({}))) as { token?: string };
  if (!r.ok || !body.token) throw new HttpError(502, 'OTP_PROVIDER_AUTH_FAILED');
  cachedToken = { token: body.token, at: Date.now() };
  return body.token;
}

/** From this moment TEST_LOGIN does nothing, even if nobody removes it. */
export const TEST_LOGIN_ENDS = Date.UTC(2027, 0, 1);
/** So a fixed code can't be guessed: 5 tries each. */
export const TEST_LOGINS_A_DAY = 10;

/** The fixed code of a phone listed in the TEST_LOGIN secret, or null. Everyone else gets an SMS. */
export function testCode(env: Env, phone: string, at = Date.now()): string | null {
  if (at >= TEST_LOGIN_ENDS) return null;
  for (const x of (env.TEST_LOGIN ?? '').split(',')) {
    const m = x.trim().match(/^(\+\d{8,15})\s*=\s*(\d{6})$/);
    // 123456 and 000000 are the first things anyone tries.
    if (m && m[1] === phone && !/^(\d)\1+$/.test(m[2]) && !'0123456789876543210'.includes(m[2])) return m[2];
  }
  return null;
}

/** Returns the provider's verification id. */
export async function sendOtp(env: Env, e164: string): Promise<string> {
  if (demoMode(env)) return 'demo';
  if (!otpConfigured(env)) throw new HttpError(503, 'OTP_NOT_CONFIGURED');
  if (smReady(env) && e164.startsWith('+91')) {
    try {
      return `sm:${await smSend(env, e164)}`;
    } catch (e) {
      if (!(e instanceof HttpError) || e.code !== 'OTP_SEND_FAILED' || !mcReady(env)) throw e;
      // The other company, if there is one. If it can't either, the first reason is the one that counts.
      return await mcSend(env, e164).catch(() => {
        throw e;
      });
    }
  }
  if (!mcReady(env)) throw new HttpError(400, 'COUNTRY_NOT_SERVED', "We can't send codes to this country yet. Use an Indian number, or Truecaller.");
  return mcSend(env, e164);
}

async function mcSend(env: Env, e164: string): Promise<string> {
  const m = e164.match(/^\+(91)(\d{10})$/) ?? e164.match(/^\+(\d{1,3})(\d{6,14})$/);
  if (!m) throw new HttpError(400, 'INVALID_PHONE');
  const [, cc, num] = m;
  const url = `${BASE}/verification/v3/send?countryCode=${cc}&customerId=${encodeURIComponent(env.MC_CUSTOMER_ID!)}&flowType=SMS&mobileNumber=${num}&otpLength=6`;
  type Reply = { responseCode?: number; message?: string; errorMessage?: string; data?: { verificationId?: string | number; errorMessage?: string | null } };
  let r!: Response;
  let body: Reply = {};
  for (let again = false; ; again = true) {
    r = await fetchT(url, { method: 'POST', headers: { authToken: await token(env) } }, 10000);
    body = (await r.json().catch(() => ({}))) as Reply;
    // A login of ours that ran out early: once more with a new one. Nothing was sent.
    if (again || (r.status !== 401 && r.status !== 403)) break;
    cachedToken = null;
  }
  const vid = body.data?.verificationId;
  if (body.responseCode === 506) throw new HttpError(429, 'OTP_ALREADY_SENT');
  if (body.responseCode === 800) throw new HttpError(429, 'OTP_LIMIT_REACHED');
  if (!r.ok || body.responseCode !== 200 || vid == null) {
    if (r.status === 401) cachedToken = null;
    // The SMS company's own reason, without the number: this is all there is to find the cause with.
    const why = String(body.data?.errorMessage ?? body.errorMessage ?? body.message ?? '').replace(/\d{6,}/g, '***').slice(0, 120);
    log.error('sms not sent', { http: r.status, provider: body.responseCode ?? null, why });
    throw new HttpError(502, 'OTP_SEND_FAILED', `We couldn't send the SMS right now. Please try again in a few minutes. (SMS ${r.status}/${body.responseCode ?? '-'}${why ? `, ${why}` : ''})`);
  }
  return String(vid);
}

export type OtpResult = 'ok' | 'wrong' | 'expired';

export async function checkOtp(env: Env, providerRef: string, phone: string, code: string): Promise<OtpResult> {
  if (providerRef === 'demo') return demoMode(env) && code === '123456' ? 'ok' : 'wrong';
  if (providerRef.startsWith('sm:') && smReady(env)) return smCheck(env, providerRef.slice(3), phone, code);
  if (!mcReady(env)) throw new HttpError(503, 'OTP_NOT_CONFIGURED');
  const url = `${BASE}/verification/v3/validateOtp?verificationId=${encodeURIComponent(providerRef)}&code=${encodeURIComponent(code)}`;
  const r = await fetchT(url, { headers: { authToken: await token(env) } }, 10000);
  const body = (await r.json().catch(() => ({}))) as { responseCode?: number; data?: { verificationStatus?: string } };
  if (body.responseCode === 200 && body.data?.verificationStatus === 'VERIFICATION_COMPLETED') return 'ok';
  if (body.responseCode === 703) return 'ok'; // already verified
  if (body.responseCode === 705) return 'expired';
  if (body.responseCode === 702 || body.responseCode === 700) return 'wrong';
  if (r.status === 401) cachedToken = null;
  throw new HttpError(502, 'OTP_CHECK_FAILED');
}
