import { log } from './log';
import { Env, HttpError, fetchT } from './util';

/**
 * "Continue with Truecaller". The app only hands over a one-time code and the secret it was asked for with (PKCE).
 * We exchange them ourselves, for OUR client id, and read the number from Truecaller. A number sent by the app is never used.
 */
const BASE = 'https://oauth-account-noneu.truecaller.com';

// The countries people can sign up from (same list as the number screen).
const NUMBERS: Record<string, RegExp> = { IN: /^91[6-9]\d{9}$/, NP: /^977\d{8,10}$/, BD: /^880\d{8,10}$/, AE: /^971\d{8,9}$/, US: /^1[2-9]\d{9}$/, GB: /^44\d{9,10}$/ };

export async function truecallerUser(env: Env, code: string, verifier: string): Promise<{ phone: string; name: string }> {
  if (!env.TRUECALLER_CLIENT_ID) throw new HttpError(503, 'TRUECALLER_OFF', 'Truecaller login is not available. Use a code by SMS instead.');
  if (!/^[\x21-\x7e]{8,4096}$/.test(code) || !/^[A-Za-z0-9._~-]{43,128}$/.test(verifier)) throw new HttpError(400, 'TRUECALLER_FAILED');
  const failed = (step: string, status: number, why = '') => {
    log.error('truecaller login failed', { step, http: status, why: why.replace(/\d{6,}/g, '***').slice(0, 80) });
    return status >= 500 || status === 429
      ? new HttpError(502, 'TRUECALLER_DOWN', "Truecaller isn't answering right now. Use a code by SMS instead.")
      : new HttpError(400, 'TRUECALLER_FAILED', "Truecaller couldn't confirm your number. Use a code by SMS instead.");
  };
  const base = env.TRUECALLER_BASE ?? BASE;
  const r = await fetchT(`${base}/v1/token`, {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ grant_type: 'authorization_code', client_id: env.TRUECALLER_CLIENT_ID, code, code_verifier: verifier }).toString(),
  });
  const t = (await r.json().catch(() => ({}))) as { access_token?: string; error?: string; message?: string };
  if (!r.ok || !t.access_token) throw failed('token', r.status, String(t.error ?? t.message ?? ''));

  const p = await fetchT(`${base}/v1/userinfo`, { headers: { authorization: `Bearer ${t.access_token}` } });
  const u = (await p.json().catch(() => ({}))) as { phone_number?: string | number; phone_number_verified?: boolean; phone_number_country_code?: string; given_name?: string; family_name?: string };
  if (!p.ok) throw failed('profile', p.status);
  const digits = String(u.phone_number ?? '').replace(/\D/g, '');
  const country = String(u.phone_number_country_code ?? '').toUpperCase();
  // Anything unclear is refused: a wrong guess would open someone else's account.
  if (u.phone_number_verified === false || !NUMBERS[country]?.test(digits)) throw failed('number', 200, `${country} ${digits.length} digits`);
  const name = [u.given_name, u.family_name].map((x) => String(x ?? '').trim()).filter(Boolean).join(' ').slice(0, 40);
  return { phone: `+${digits}`, name };
}
