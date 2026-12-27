import { execFileSync, spawn } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { generateKeyPairSync } from 'node:crypto';
import { createServer } from 'node:http';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

export const OLA_KEY = 'ola-secret-key';

/** Starts the real server (workerd + a fresh local database) once for all tests, and a stand-in for Ola Maps. */
export default async function setup() {
  const ola = createServer((q, r) => {
    const u = new URL(q.url!, 'http://x');
    if (u.searchParams.get('api_key') !== OLA_KEY) return void r.writeHead(401).end();
    if (u.pathname.endsWith('.json')) {
      r.writeHead(200, { 'content-type': 'application/json' });
      return void r.end(JSON.stringify({ sources: { a: { url: `http://127.0.0.1:8798/tiles/vector/v1/data/planet.json?api_key=${OLA_KEY}` } }, sprite: 'http://127.0.0.1:8798/tiles/vector/v1/sprite' }));
    }
    r.writeHead(200, { 'content-type': 'application/x-protobuf' });
    r.end('tile');
  }).listen(8798);
  // Google's push service: remembers what it was sent; 'busy' tokens fail the first time.
  const pushes: { token: string; data: Record<string, string>; at: number }[] = [];
  const failed = new Set<string>();
  const fcm = createServer(async (q, r) => {
    let body = '';
    for await (const x of q) body += x;
    r.setHeader('content-type', 'application/json');
    if (q.url === '/pushes') return void r.end(JSON.stringify(pushes));
    if (q.url === '/token') return void r.end('{"access_token":"t","expires_in":3600}');
    const m = JSON.parse(body).message;
    if (m.token.startsWith('busy') && !failed.has(m.token)) {
      failed.add(m.token);
      return void r.writeHead(503).end('{}');
    }
    pushes.push({ token: m.token, data: m.data, at: Date.now() });
    r.end('{}');
  }).listen(8796);
  // Truecaller: each code works once, only with its own secret and our client id.
  const used = new Set<string>();
  const truecaller = createServer(async (q, r) => {
    let body = '';
    for await (const x of q) body += x;
    r.setHeader('content-type', 'application/json');
    if (q.url === '/v1/token' && q.method === 'POST') {
      const f = new URLSearchParams(body);
      const code = f.get('code') ?? '';
      const ok = f.get('grant_type') === 'authorization_code' && f.get('client_id') === 'test-client' && f.get('code_verifier') === 'v'.repeat(43) && code.startsWith('code-') && !used.has(code);
      used.add(code);
      return void (ok ? r.end(JSON.stringify({ access_token: code.slice(5) })) : r.writeHead(400).end('{"error":"invalid_grant"}'));
    }
    const [number, country, verified] = (q.headers.authorization ?? '').replace('Bearer ', '').split('.');
    if (number === 'down') return void r.writeHead(503).end('{}');
    r.end(JSON.stringify({ sub: 'x', given_name: 'Riya', family_name: 'Kapoor', phone_number: number, phone_number_country_code: country, phone_number_verified: verified !== 'no' }));
  }).listen(8795);
  const pem = generateKeyPairSync('rsa', { modulusLength: 2048 }).privateKey.export({ type: 'pkcs8', format: 'pem' });
  const sa = JSON.stringify({ project_id: 'p', client_email: 'x@y', private_key: pem, token_uri: 'http://127.0.0.1:8796/token' });
  const dir = mkdtempSync(join(tmpdir(), 'baatly-'));
  const cfg = '.test.toml';
  const vars = `[vars]\nSERVER_SECRET = "test-secret"\nADMIN_PHONES = "+919800000001"\nTEST_LOGIN = "+919800000077=482913, +919800000078=123456"\nOLA_MAPS_KEY = "${OLA_KEY}"\nOLA_BASE = "http://127.0.0.1:8798/"\nFCM_BASE = "http://127.0.0.1:8796"\nTRUECALLER_BASE = "http://127.0.0.1:8795"\nFCM_SERVICE_ACCOUNT = ${JSON.stringify(sa)}\n`;
  writeFileSync(cfg, readFileSync('wrangler.toml', 'utf8').replace('[vars]\n', vars).replace(/(TRUECALLER_CLIENT_ID = )"[^"]+"/, '$1"test-client"').replace(/database_id = "[^"]+"/, 'database_id = "test-local"')
    // All tests come from one address, faster than any person: this limit would stop the tests themselves.
    .replace(/(name = "RL_AUTH"[\s\S]*?limit = )\d+/, (_, head) => head + '5000'));
  process.env.BAATLY_TEST_DIR = dir;
  const args = ['--local', '--config', cfg, '--persist-to', dir];
  execFileSync('npx', ['wrangler', 'd1', 'migrations', 'apply', 'baatly-db', ...args], { stdio: 'pipe', env: { ...process.env, CI: 'true' } });
  const p = spawn('npx', ['wrangler', 'dev', '--port', '8799', ...args], { detached: true, stdio: ['ignore', 'pipe', 'pipe'] });
  let out = '';
  for (const s of [p.stdout, p.stderr]) s.on('data', (d) => (out += d));
  const until = Date.now() + 60_000;
  while (!(await fetch('http://127.0.0.1:8799/').then((r) => r.ok, () => false))) {
    if (Date.now() > until) throw new Error(`The server didn't start:\n${out}`);
    await new Promise((r) => setTimeout(r, 300));
  }
  return () => {
    writeFileSync(join(tmpdir(), 'baatly-test.log'), out);
    process.kill(-p.pid!, 'SIGTERM');
    ola.close();
    fcm.close();
    truecaller.close();
    rmSync(cfg, { force: true });
    rmSync(dir, { recursive: true, force: true });
  };
}
