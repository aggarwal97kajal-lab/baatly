// Prints the secrets to set as JSON (for "wrangler secret bulk"). Reads GitHub secrets from the environment.
// argv[2]: names already on the server.
import { randomBytes } from 'node:crypto';
import { writeFileSync } from 'node:fs';
const have = new Set(JSON.parse(process.argv[2] || '[]').map((x) => x.name));
const e = process.env;
const out = {};
const note = (m) => console.log(`::notice::${m}`);
const pair = (names, missing) => {
  if (names.every((n) => e[n])) for (const n of names) out[n] = e[n];
  else if (missing) note(missing);
};
pair(['STARTMESSAGING_KEY'], 'STARTMESSAGING_KEY not set - login codes go through Message Central, if that is set');
pair(['MC_CUSTOMER_ID', 'MC_PASSWORD'], e.STARTMESSAGING_KEY ? '' : 'No SMS company set - server runs in TEST mode (OTP 123456)');
pair(['TURN_KEY_ID', 'TURN_KEY_TOKEN'], 'TURN keys not set - calls may fail on some mobile networks');
pair(['RESEND_KEY'], 'RESEND_KEY not set - support messages and alerts are not e-mailed');
pair(['KLIPY_KEY'], 'KLIPY_KEY not set - GIF search off');
pair(['OLA_MAPS_KEY'], 'OLA_MAPS_API_KEY not set - OpenStreetMap is used');
pair(['ADMIN_PHONES'], 'ADMIN_PHONES not set - nobody can open Settings > Admin');
// Taken off GitHub: also off the server.
if (e.TEST_LOGIN) out.TEST_LOGIN = e.TEST_LOGIN;
else if (have.has('TEST_LOGIN')) out.TEST_LOGIN = 'off';
if (e.FCM_SERVICE_ACCOUNT) {
  const j = JSON.parse(e.FCM_SERVICE_ACCOUNT);
  if (!j.private_key || !j.client_email || !j.project_id) throw new Error('FCM_SERVICE_ACCOUNT is not a Firebase service-account JSON');
  out.FCM_SERVICE_ACCOUNT = e.FCM_SERVICE_ACCOUNT;
} else note('FCM_SERVICE_ACCOUNT not set - push notifications off');
// Made once, known only to the server. PINs depend on it, so it's never replaced.
if (!have.has('SERVER_SECRET')) out.SERVER_SECRET = randomBytes(32).toString('base64url');
writeFileSync(process.argv[3], JSON.stringify(out), { mode: 0o600 });
console.log(`Setting: ${Object.keys(out).join(', ')}`);
