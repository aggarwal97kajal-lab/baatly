import { execFileSync } from 'node:child_process';

export const B = 'http://127.0.0.1:8799';
export type User = { token: string; id: string; number: string };

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export async function call(method: string, path: string, body?: unknown, u?: { token: string }): Promise<any> {
  const r = await fetch(B + path, {
    method,
    redirect: 'manual',
    headers: { 'content-type': 'application/json', ...(u ? { authorization: `Bearer ${u.token}` } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await r.text();
  let j = {};
  try {
    j = JSON.parse(text);
  } catch {}
  return { status: r.status, headers: r.headers, text, ...j };
}

/** Runs SQL directly on the test database. */
export function sql<T = Record<string, unknown>>(q: string): T[] {
  const run = () =>
    execFileSync('npx', ['wrangler', 'd1', 'execute', 'baatly-db-asia', '--local', '--json', '--config', '.test.toml', '--persist-to', process.env.BAATLY_TEST_DIR!, '--command', q], {
      stdio: ['ignore', 'pipe', 'pipe'],
    }).toString();
  let out = '';
  // The running server can hold the database for a moment.
  for (let i = 0; !out; i++) {
    try {
      out = run();
    } catch (e) {
      if (i === 2) throw e;
    }
  }
  return JSON.parse(out.slice(out.indexOf('[')))[0].results;
}

/** Logs in with the test code. The limit on codes per internet address is cleared first: all tests share one. */
export async function login(number: string, name = `User ${number.slice(-2)}`): Promise<User> {
  const o = await call('POST', '/v1/auth/otp/send', { countryCode: '+91', number });
  if (!o.requestId) throw new Error(`no code: ${o.text}`);
  const v = await call('POST', '/v1/auth/otp/verify', { requestId: o.requestId, code: '123456', device: 'test' });
  if (!v.token) throw new Error(`no login: ${v.text}`);
  await call('PATCH', '/v1/me', { name }, v);
  return { token: v.token, id: v.user.id, number };
}

export const wait = (ms: number) => new Promise((r) => setTimeout(r, ms));
