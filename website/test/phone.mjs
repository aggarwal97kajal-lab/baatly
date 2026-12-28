// A stand-in for the phone app, for the tests: the same calls and the same encryption.
import { gzipSync } from 'node:zlib';
import * as C from '../public/js/crypto.js';

export const API = 'http://127.0.0.1:8799';
export const wait = (ms) => new Promise((r) => setTimeout(r, ms));

export class Phone {
  static async login(number, name) {
    const p = new Phone();
    const o = await p.call('POST', '/v1/auth/otp/send', { countryCode: '+91', number });
    const v = await p.call('POST', '/v1/auth/otp/verify', { requestId: o.requestId, code: '123456', device: 'test' });
    Object.assign(p, { token: v.token, id: v.user.id, number, name, got: [], keys: new Map() });
    p.seed = C.random(32);
    p.me = await C.identity(p.seed);
    await p.call('PATCH', '/v1/me', { name });
    await p.call('PUT', '/v1/keys', { x25519: C.b64u(p.me.pub) });
    p.ws = new WebSocket(API.replace('http', 'ws') + '/v1/ws', { headers: { authorization: `Bearer ${p.token}` } });
    p.ws.onmessage = (e) => e.data !== 'pong' && p.got.push(JSON.parse(e.data));
    await new Promise((r, x) => ((p.ws.onopen = r), (p.ws.onerror = x)));
    p.timer = setInterval(() => p.ws.send('ping'), 10_000);
    return p;
  }
  async call(method, path, body, raw) {
    const r = await fetch(API + path, { method, headers: { ...(this.token ? { authorization: `Bearer ${this.token}` } : {}), 'content-type': raw ? 'application/octet-stream' : 'application/json' }, body: raw ?? (body ? JSON.stringify(body) : undefined) });
    const d = await r.json().catch(() => ({}));
    if (!r.ok) throw Object.assign(new Error(`${method} ${path}: ${r.status} ${JSON.stringify(d)}`), { status: r.status });
    return d;
  }
  async keyOf(id) {
    if (!this.keys.has(id)) this.keys.set(id, C.unb64((await this.call('GET', `/v1/users/${id}`)).user.x25519));
    return this.keys.get(id);
  }
  /** Waits for an event of this kind that `ok` likes; opens what is sealed. */
  async next(type, ok = () => true, ms = 15_000) {
    for (const end = Date.now() + ms; Date.now() < end; await wait(50)) {
      for (const ev of this.got) {
        if (ev.type !== type || ev.seen) continue;
        if (ev.body && !ev.plain) ev.plain = await C.open(this.me, ev.body, type === 'self' ? this.me.pub : await this.keyOf(ev.from));
        if (ok(ev)) return (ev.seen = true), ev;
      }
    }
    throw new Error(`no ${type} came: ${JSON.stringify(this.got.map((x) => [x.type, x.plain, x.status]))}`);
  }
  async send(to, plain, { id = C.newId(), silent, group } = {}) {
    plain = { ts: Date.now(), ...plain };
    if (group) {
      const { group: g } = await this.call('GET', `/v1/groups/${group}`);
      const bodies = {};
      for (const m of g.members) if (m.id !== this.id && m.x25519) bodies[m.id] = await C.seal(this.me, plain, C.unb64(m.x25519));
      await this.call('POST', `/v1/groups/${group}/messages`, { msgId: id, bodies, ...(silent ? { silent, control: true } : {}) });
    } else await this.call('POST', '/v1/messages', { to, msgId: id, body: await C.seal(this.me, plain, await this.keyOf(to)), ...(silent ? { silent } : {}) });
    return id;
  }
  async file(data) {
    const { key, blob } = await C.lock(data);
    return { id: (await this.call('POST', '/v1/media', null, blob)).id, k: C.b64(key), size: data.length };
  }
  self = async (x) => this.call('POST', '/v1/self', { body: await C.seal(this.me, x, this.me.pub) });

  // ---- linking a browser
  async approve(id, pub) {
    this.sk = C.random(32);
    const { box, eph } = await sealBox({ v: 1, uid: this.id, seed: C.b64(this.seed), sk: C.b64(this.sk), name: this.name }, C.unb64(pub));
    await this.call('POST', '/v1/web/approve', { id, eph, box });
    return this.next('web_linked');
  }
  async byCode(code) {
    for (const l of (await this.call('GET', '/v1/web/links')).links) if ((await C.tagOf(code, C.unb64(l.pub))) === l.tag) return this.approve(l.id, l.pub);
    throw new Error('wrong code');
  }
  async history(n, of, j) {
    const S = crypto.subtle, iv = C.random(12);
    const k = await S.importKey('raw', this.sk, 'AES-GCM', false, ['encrypt']);
    const blob = C.cat(iv, new Uint8Array(await S.encrypt({ name: 'AES-GCM', iv }, k, gzipSync(JSON.stringify(j)))));
    return this.call('PUT', `/v1/web/sync/${n}?of=${of}`, null, blob);
  }
  close() {
    clearInterval(this.timer);
    this.ws.close();
  }
}

async function sealBox(x, to) {
  const S = crypto.subtle, eph = await C.pair();
  const dh = await S.deriveBits({ name: 'X25519', public: await S.importKey('raw', to, { name: 'X25519' }, false, []) }, eph.priv, 256);
  const h = await S.importKey('raw', dh, 'HKDF', false, ['deriveKey']);
  const key = await S.deriveKey({ name: 'HKDF', hash: 'SHA-256', salt: C.cat(eph.pub, to), info: new TextEncoder().encode('baatly-web-v1') }, h, { name: 'AES-GCM', length: 256 }, false, ['encrypt']);
  const iv = C.random(12);
  return { eph: C.b64u(eph.pub), box: C.b64u(C.cat(iv, new Uint8Array(await S.encrypt({ name: 'AES-GCM', iv }, key, new TextEncoder().encode(JSON.stringify(x)))))) };
}
