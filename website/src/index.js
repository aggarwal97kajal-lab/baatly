/**
 * In front of the API for the browser. The login is in a cookie that page scripts can't read;
 * here it becomes the header the API knows. The page itself never sees it.
 */
const COOKIE = '__Host-baatly';
const OPEN = new Set(['/v1/web/link', '/v1/web/claim']);
const YEAR = 365 * 86400;

const say = (status, error, message) => Response.json({ error, message }, { status, headers: { 'cache-control': 'no-store' } });
const login = (req) => {
  const m = (req.headers.get('cookie') ?? '').match(new RegExp(`(?:^|;\\s*)${COOKIE}=([\\w-]{20,200})`));
  return m ? m[1] : null;
};
const cookie = (value, age) => `${COOKIE}=${value}; Path=/; Secure; HttpOnly; SameSite=Strict${age === null ? '' : `; Max-Age=${age}`}`;

export default {
  /** Every answer says what time it really is: the computer's own clock may be days off. */
  async fetch(req, env) {
    const res = await answer(req, env);
    if (res.status === 101 || !new URL(req.url).pathname.startsWith('/v1/')) return res;
    const out = new Response(res.body, res);
    out.headers.set('x-now', String(Date.now()));
    return out;
  },
};

async function answer(req, env) {
  const url = new URL(req.url);
  if (!url.pathname.startsWith('/v1/')) return env.ASSETS.fetch(req);

  const ws = req.headers.get('upgrade')?.toLowerCase() === 'websocket';
  // Only our own page may ask, whatever another site tries with this browser's cookie.
  const origin = req.headers.get('origin');
  if ((ws || req.method !== 'GET' || origin) && origin !== url.origin) return say(403, 'WRONG_ORIGIN');
  const site = req.headers.get('sec-fetch-site');
  if (site && site !== 'same-origin') return say(403, 'WRONG_ORIGIN');

  const token = login(req);
  const open = OPEN.has(url.pathname);
  if (!token && !open) return say(401, 'UNAUTHORIZED');

  const headers = new Headers(req.headers);
  for (const h of ['cookie', 'authorization', 'x-user', 'x-me', 'x-web', 'x-session']) headers.delete(h);
  if (!open) headers.set('authorization', `Bearer ${token}`);

  let body = req.body;
  let stay = false;
  if (url.pathname === '/v1/web/claim') {
    const b = await req.json().catch(() => ({}));
    stay = b.stay === true;
    body = JSON.stringify({ id: b.id, secret: b.secret, wait: true });
    headers.delete('content-length');
  }
  const has = req.method !== 'GET' && req.method !== 'HEAD';
  const res = await env.API.fetch(`https://api${url.pathname}${url.search}`, { method: req.method, headers, ...(has ? { body } : {}) });
  if (ws) return res;

  if (url.pathname === '/v1/web/claim' && res.ok) {
    const { token: fresh, ...rest } = await res.json();
    const out = Response.json(rest, { headers: { 'cache-control': 'no-store' } });
    if (fresh) out.headers.set('set-cookie', cookie(fresh, stay ? YEAR : null));
    return out;
  }
  if (!open && (res.status === 401 || (url.pathname === '/v1/auth/logout' && res.ok))) {
    const out = new Response(res.body, res);
    out.headers.set('set-cookie', cookie('', 0));
    return out;
  }
  return res;
}
