import * as C from './crypto.js';
import * as store from './store.js';

// What this browser knows, what comes in, and what goes out.
export const st = {
  me: null, // { id, name }
  rr: true, // read receipts
  chats: new Map(),
  people: {}, // id -> name, as saved on the phone
  sync: { n: 0, of: 0 }, // pieces of history
  loaded: false, // the first piece is here
  online: false,
  open: null, // id of the chat on screen
};
let mine; // my identity key
let sk; // the key for history from the phone
let onChange = () => {};
let onOut = () => {};
export const listen = (change, out) => ((onChange = change), (onOut = out));
/** My phone put someone into its contacts, or couldn't. */
let onSaved = () => {};
export const saved = (f) => (onSaved = f);
/** What calls.js wants to hear: an event of a call, and that the connection is back. */
let phone = { event() {}, back() {}, message() {} };
let news = () => {};
/** Stories, channels and groups of a community: something is new there. */
export const onNews = (f) => (news = f);
export const answer = (x) => (phone = x);

const KIND = { voice: 1, image: 2, doc: 3, poll: 5, location: 6, contact: 7, event: 8, video: 9, checklist: 11, ledger: 12, capsule: 13, screen: 14 };
const CONTROLS = ['del', 'opened', 'vote', 'pin', 'unpin', 'live', 'edit', 'cl', 'hs', 'vz', 'nsh', 'rx', 'ss', 'tpc'];
const FAILED = 'Waiting for this message. Open BAATLY on your phone.';
const safeId = (x) => typeof x === 'string' && /^[\w-]{1,64}$/.test(x);

// ------------------------------------------------------------------ the time
/** How far this computer's clock is off. A message must not land days back in the chat because of it. */
let skew = 0;
export const now = () => Date.now() + skew;
function clockFrom(r, asked) {
  const t = Number(r.headers.get('x-now'));
  if (!t || Date.now() - asked > 3000) return; // too slow to tell (or it waited for the phone)
  const off = Math.round(t - (asked + Date.now()) / 2);
  if (Math.abs(off - skew) < 1500) return; // only the road there and back
  skew = Math.abs(off) < 1500 ? 0 : off;
  if (st.me) dirty.add('sync');
}

// ------------------------------------------------------------------ server
export class ApiError extends Error {
  constructor(status, code, message) {
    super(message || 'Something went wrong');
    this.status = status;
    this.code = code;
  }
}
const OFFLINE = "You're offline. Check your internet.";
export async function api(method, path, body) {
  let r;
  const asked = Date.now();
  try {
    r = await fetch(path, { method, ...(body === undefined ? {} : { body: JSON.stringify(body), headers: { 'content-type': 'application/json' } }), cache: 'no-store' });
  } catch {
    throw new ApiError(0, 'OFFLINE', OFFLINE);
  }
  clockFrom(r, asked);
  const d = await r.json().catch(() => ({}));
  if (r.status === 401 && !path.startsWith('/v1/web/claim')) out('session');
  if (!r.ok) throw new ApiError(r.status, d.error, d.message);
  return d;
}
async function bytes(path, range) {
  let r;
  try {
    r = await fetch(path, { headers: range ? { range } : {} });
  } catch {
    throw new ApiError(0, 'OFFLINE', OFFLINE);
  }
  if (r.status === 401) out('session');
  if (!r.ok) throw new ApiError(r.status, 'GONE', r.status === 404 ? 'This file is no longer on the server. Look for it on your phone.' : "Couldn't download it. Try again.");
  return r.arrayBuffer();
}
/** With progress, which fetch can't tell. */
const upload = (method, path, blob, progress) =>
  new Promise((ok, no) => {
    const x = new XMLHttpRequest();
    x.open(method, path);
    x.setRequestHeader('content-type', 'application/octet-stream');
    x.upload.onprogress = (e) => progress?.(e.loaded);
    x.onload = () => {
      let d = {};
      try {
        d = JSON.parse(x.responseText);
      } catch {}
      x.status < 300 ? ok(d) : no(new ApiError(x.status, d.error, d.message));
    };
    x.onerror = () => no(new ApiError(0, 'OFFLINE', OFFLINE));
    x.send(blob);
  });

// ------------------------------------------------------------------ keeping it
const dirty = new Set(); // 'me' | 'people' | 'sync' | 'c:<chat>' | 'm:<chat>:<bucket>'
const bucketOf = (m) => Math.floor(m.at / (2 * 86400_000));
const keep = (c, m) => dirty.add(m ? `m:${c.id}:${bucketOf(m)}` : `c:${c.id}`);
let saving = Promise.resolve();
let timer;

function changed() {
  onChange();
  timer ??= setTimeout(() => ((timer = null), flush().catch(() => {})), 500);
}

/** Done when everything until now is on disk. */
export const flush = () => (saving = saving.catch(() => {}).then(save));
async function save() {
  if (!st.me || !dirty.size) return;
  const keys = [...dirty];
  dirty.clear();
  try {
    await store.write(
      keys.map((k) => {
        if (k === 'people') return [k, st.people];
        if (k === 'sync') return [k, { ...st.sync, loaded: st.loaded, rr: st.rr, skew, calls: callsAt, aud: st.aud }];
        const [t, id, b] = k.split(':');
        const c = st.chats.get(id);
        if (t === 'c') return [k, c && (({ msgs, typing, presence, reading, ...x }) => x)(c)];
        const l = c?.msgs.filter((m) => bucketOf(m) === Number(b)).map(({ busy, p, file, late, ...m }) => m) ?? [];
        return [k, l.length ? l : undefined];
      }),
    );
  } catch (e) {
    keys.forEach((k) => dirty.add(k));
    throw e;
  }
}

export async function load() {
  const me = await store.get('me');
  if (!me) return false;
  mine = await C.identity(C.unb64(me.seed));
  sk = C.unb64(me.sk);
  st.me = { id: me.id, name: me.name };
  st.people = (await store.get('people')) ?? {};
  const s = (await store.get('sync')) ?? {};
  st.sync = { n: s.n ?? 0, of: s.of ?? 0 };
  st.loaded = !!s.loaded;
  st.rr = s.rr !== false;
  skew ||= s.skew ?? 0;
  callsAt = s.calls ?? 0;
  st.aud = s.aud ?? null;
  for (const [, c] of await store.all('c:')) st.chats.set(c.id, { ...c, msgs: [] });
  for (const [k, l] of await store.all('m:')) st.chats.get(k.split(':')[1])?.msgs.push(...l);
  for (const c of st.chats.values()) c.msgs.sort((a, b) => a.at - b.at);
  return true;
}

/** `box`: what the phone handed over. */
export async function begin(user, box, stay) {
  if (box.uid !== user) throw new Error('not mine');
  await store.newStore(stay);
  await store.write([['me', { id: user, name: box.name ?? '', seed: box.seed, sk: box.sk }]]);
  return load();
}

function forget() {
  st.me = null;
  mine = sk = null;
  st.chats.clear();
  st.people = {};
  st.loaded = false;
  st.sync = { n: 0, of: 0 };
  callsAt = 0;
  st.aud = null;
  st.open = null;
  dirty.clear();
  peers.clear();
  files.forEach((f) => URL.revokeObjectURL(f.url));
  files.clear();
}

let leaving = false;
/** Logged out, here or from the phone: nothing stays behind. */
export async function out(why) {
  if (leaving || !st.me) return;
  leaving = true;
  stop();
  if (why === 'me') await api('POST', '/v1/auth/logout', {}).catch(() => {});
  forget();
  await store.wipe().catch(() => {});
  leaving = false;
  onOut(why);
}

// ------------------------------------------------------------------ people
const peers = new Map(); // id -> { key, name, ver, request, at }
async function lookUp(ids) {
  for (let i = 0; i < ids.length; i += 90) {
    const d = await api('POST', '/v1/users/batch', { ids: ids.slice(i, i + 90) });
    for (const u of d.users) peers.set(u.id, { key: u.x25519 ? C.unb64(u.x25519) : null, name: u.name || (u.username ? '@' + u.username : u.phone) || '', about: u.about ?? '', ver: u.photo_ver ?? 0, request: !!u.request, at: Date.now() });
    for (const u of d.users) {
      const c = chatOf(u.id);
      if (c && (c.pv ?? 0) !== (u.photo_ver ?? 0)) (c.pv = u.photo_ver ?? 0), keep(c);
    }
  }
}
/** Everyone's photo as it is now: the phone sends the chats without them. */
let lookedAt = 0;
async function lookAll(now) {
  if (!st.me || (!now && Date.now() - lookedAt < 300_000)) return;
  lookedAt = Date.now();
  try {
    await lookUp([...new Set([st.me.id, ...[...st.chats.values()].map((c) => c.peer), ...Object.keys(st.people)].filter(Boolean))].slice(0, 1800));
    changed();
  } catch {
    lookedAt = 0; // the next time we are online
  }
}
async function peer(id, maxAge = 6 * 3600_000) {
  const p = peers.get(id);
  if (p && Date.now() - p.at < maxAge) return p;
  await lookUp([id]);
  return peers.get(id) ?? { key: null, name: '', ver: 0 };
}
export const nameOf = (id, c) => (id === st.me?.id ? 'You' : c?.as?.[id] || st.people[id] || peers.get(id)?.name || c?.names?.[id] || 'Someone');

const initials = (n) => (n.match(/[\p{L}\p{N}]+/gu) ?? ['?']).slice(0, 2).map((w) => [...w][0].toUpperCase()).join('');
const colour = (id) => [...id].reduce((a, x) => a + x.charCodeAt(0), 0) % 7;

/** On the phone only: locked or vanishing, or sharing is stopped in it. */
export const closed = (c) => !!(c.hide || c.ns1 || c.ns2);

/** The chat with myself. */
export const isMe = (c) => !!c?.peer && c.peer === st.me?.id;
async function direct(id) {
  const have = [...st.chats.values()].find((c) => c.peer === id);
  if (have) return have;
  if (id === st.me.id) {
    const n = st.me.name || 'You', c = { id: 'notes', peer: id, name: st.me.name ? `${n} (You)` : n, initials: initials(n), color: 2, about: 'Message yourself', unread: 0, msgs: [] };
    st.chats.set(c.id, c);
    keep(c);
    return c;
  }
  const p = await peer(id, 0);
  const name = st.people[id] || p.name || 'Unknown';
  const c = { id, peer: id, name, initials: initials(name), color: colour(id), about: p.about, pv: p.ver, unread: 0, msgs: [], ...(p.request ? { hide: 1 } : {}) };
  st.chats.set(c.id, c);
  keep(c);
  return c;
}
/** A chat with someone there is none with yet. */
export const chatWith = async (id) => {
  const c = await direct(id);
  changed();
  return c;
};

async function group(gid, fresh) {
  let c = [...st.chats.values()].find((x) => x.gid === gid);
  if (c && !fresh && c.mem && c.at2 > Date.now() - 6 * 3600_000) return c;
  let g;
  try {
    g = (await api('GET', `/v1/groups/${gid}`)).group;
  } catch (e) {
    if (e.status !== 403 && e.status !== 404) throw e;
    if (c) {
      c.left = true;
      keep(c);
    }
    return c ?? null;
  }
  if (!c) {
    c = { id: 'g_' + gid, gid, group: true, color: colour(gid), unread: 0, msgs: [] };
    st.chats.set(c.id, c);
  }
  Object.assign(c, { name: g.name, initials: initials(g.name), pv: g.photo_ver ?? 0, sm: g.send_messages, mem: g.members.map((m) => m.id), adm: g.members.filter((m) => m.role === 'admin').map((m) => m.id), at2: Date.now(), left: false });
  c.names = Object.fromEntries(g.members.map((m) => [m.id, m.name || (m.username ? '@' + m.username : m.phone)]));
  c.as = Object.fromEntries(g.members.filter((m) => m.as?.name).map((m) => [m.id, m.as.name]));
  for (const m of g.members) if (m.x25519) peers.set(m.id, { ...peers.get(m.id), key: C.unb64(m.x25519), name: m.name, ver: m.photo_ver ?? 0, at: Date.now() });
  keep(c);
  return c;
}

export const canWrite = (c) => (c.left ? "You're not in this group any more" : c.blk ? 'You blocked this contact' : c.gid && c.sm === 'admins' && !(c.adm ?? []).includes(st.me.id) ? 'Only admins can send messages' : null);

// ------------------------------------------------------------------ messages
function add(c, m) {
  let i = c.msgs.length;
  while (i && c.msgs[i - 1].at > m.at) i--;
  c.msgs.splice(i, 0, m);
  keep(c, m);
}
const find = (c, id) => c.msgs.findLast((m) => m.id === id);
function drop(c, m) {
  const i = c.msgs.indexOf(m);
  if (i < 0) return;
  c.msgs.splice(i, 1);
  keep(c, m);
}
function empty(c) {
  c.msgs.forEach((m) => keep(c, m));
  c.msgs = [];
  c.unread = 0;
  keep(c);
}
function wipe(m) {
  m.t = '';
  m.dl = true;
  for (const k of ['md', 'k', 'vs', 'r', 'rx']) delete m[k];
}

const controlOf = (p) => CONTROLS.some((k) => p[k] !== undefined && p[k] !== null);
const inTime = (m, at, ts, min) => at - m.at < min * 60_000 || (typeof ts === 'number' && at - m.at < 3 * 86400_000 && ts - m.at < min * 60_000);

/** An instruction in a chat, from someone else or (from me) from my phone. */
function control(c, from, p, at) {
  const me = from === st.me.id;
  if (p.vz !== undefined) {
    if (p.vz === true && !c.gid) (c.hide = 1), empty(c);
    return;
  }
  if (p.nsh !== undefined) {
    if (p.nsh === true && !c.gid) (c[me ? 'ns1' : 'ns2'] = true), empty(c);
    return;
  }
  const own = (m) => m && !m.dl && (me ? m.me : !m.me && (!m.f || m.f === from));
  let m;
  if (p.rx) {
    m = find(c, p.rx.m);
    const e = String(p.rx.e ?? '');
    if (!m || m.dl) return;
    if (me) e && e.length <= 16 ? (m.r = e) : delete m.r;
    else {
      m.rx ??= {};
      e && e.length <= 16 ? (m.rx[from] = e) : delete m.rx[from];
    }
  } else if (typeof p.del === 'string') {
    m = find(c, p.del);
    if (!own(m) || (!me && !inTime(m, at, p.ts, 10))) return;
    wipe(m);
  } else if (p.edit) {
    m = find(c, p.edit.id);
    if (!own(m) || (!me && !inTime(m, at, p.ts, 20))) return;
    m.t = String(p.edit.t ?? m.t);
    m.md = { ...m.md, ed: true };
  } else if (typeof p.opened === 'string') {
    m = find(c, p.opened);
    if (m?.me) m.op = true;
  } else if (p.vote) {
    m = find(c, p.vote.m);
    if (m?.k === KIND.poll) m.md.votes = { ...m.md.votes, [from]: (p.vote.c ?? []).map(Number) };
  }
  if (m) keep(c, m);
}

function fromPayload(id, p, at, extra) {
  const md = p.md && typeof p.md === 'object' && Object.keys(p.md).length ? p.md : undefined;
  return { id, t: String(p.t ?? ''), at: typeof p.ts === 'number' ? Math.min(p.ts, now() + 60_000) : at, ...(md ? { md } : {}), ...(KIND[md?.type] ? { k: KIND[md.type] } : {}), ...(md?.dur ? { vs: md.dur } : {}), ...(p.tp?.i ? { tpc: p.tp.i } : {}), ...extra };
}
function topic(c, tag) {
  if (!tag?.i || (c.tps ?? []).some((t) => t.i === tag.i)) return;
  c.tps = [...(c.tps ?? []), { i: String(tag.i), n: String(tag.n ?? '').slice(0, 60), c: tag.c }];
  keep(c);
}

const early = new Map(); // receipts that were faster than the message
async function onMessage(ev) {
  if (!safeId(ev.msgId)) return;
  const c = ev.group ? await group(ev.group) : await direct(ev.from);
  if (!c || closed(c)) return;
  if (c.typing) delete c.typing[ev.from];
  let p;
  for (const age of [undefined, 0]) {
    const k = (await peer(ev.from, age)).key;
    try {
      if (k) p = await C.open(mine, ev.body, k);
    } catch {}
    if (p) break;
  }
  if (!p) {
    if (!find(c, ev.msgId) && !ev.silent) add(c, { id: ev.msgId, t: FAILED, at: ev.at, f: ev.from, bad: 1 });
    return;
  }
  if (p.ns === 1 && !ev.group) return control(c, ev.from, { nsh: true }, ev.at);
  if (controlOf(p)) return control(c, ev.from, p, ev.at);
  if (ev.ctl || (!String(p.t ?? '').trim() && !p.md)) return;
  const old = find(c, ev.msgId);
  if (old && !old.bad) return;
  if (old) drop(c, old);
  topic(c, p.tp);
  if (p.md?.once) p.md = { type: p.md.type, once: true };
  if (!ev.group && p.md?.od !== 1 && (c.dis ?? 0) !== (p.ttl ?? 0)) c.dis = p.ttl ?? 0;
  add(c, fromPayload(ev.msgId, p, ev.at, { f: ev.from, ...(p.ttl > 0 ? { x: now() + p.ttl * 1000 } : {}) }));
  c.unread = (c.unread ?? 0) + 1;
  if (c.archived && !c.keepArch) c.archived = false;
  keep(c);
  // Two ticks for them at once, also when my phone is off. Blue ones if I am looking.
  if (!(st.open === c.id && inFront())) again(() => quick('/v1/receipts', { to: ev.from, msgIds: [ev.msgId], status: 'delivered', ...(c.gid ? { group: c.gid } : {}) }), 2);
  if (now() - ev.at < 90_000 && !ev.silent && !(st.open === c.id && inFront())) phone.message(c, find(c, ev.msgId));
  readNow();
}

function receipt(ev) {
  const c = ev.group ? [...st.chats.values()].find((x) => x.gid === ev.group) : [...st.chats.values()].find((x) => x.peer === ev.from);
  for (const id of ev.msgIds ?? []) {
    const m = c && find(c, id);
    if (!m) {
      if (early.size > 500) early.delete(early.keys().next().value);
      early.set(id, [...(early.get(id) ?? []), { ...ev, msgIds: [id] }]);
      continue;
    }
    if (!m.me) continue;
    let s = ev.status === 'read' && st.rr ? 3 : 2;
    if (ev.group) {
      const seen = (k) => (m[k] = [...new Set([...(m[k] ?? []), ev.from])]);
      seen('db');
      if (ev.status === 'read') seen('rb');
      const others = (c.mem ?? []).filter((u) => u !== st.me.id);
      const every = (k) => others.length && others.every((u) => m[k]?.includes(u));
      s = every('rb') && st.rr ? 3 : every('db') ? 2 : 0;
    }
    if (s > (m.s ?? 0)) m.s = s;
    keep(c, m);
  }
}

/** From my phone: what I do there, and what changed in my chats. */
async function onSelf(ev) {
  const x = await C.open(mine, ev.body, mine.pub);
  if (x.k === 'out') {
    const c = x.g ? await group(x.g) : await direct(x.u);
    if (!c || closed(c)) return;
    const p = x.p ?? {};
    if (controlOf(p)) return control(c, st.me.id, p, ev.at);
    if (!safeId(x.id) || find(c, x.id)) return;
    topic(c, p.tp);
    add(c, fromPayload(x.id, p, ev.at, { me: true, s: isMe(c) ? 3 : 1, ...(p.ttl > 0 ? { x: (p.ts ?? ev.at) + p.ttl * 1000 } : {}) }));
    (early.get(x.id) ?? []).forEach(receipt);
    early.delete(x.id);
  } else if (x.k === 'read') {
    const c = st.chats.get(x.c);
    if (c) (c.unread = 0), keep(c);
  } else if (x.k === 'chats') {
    (x.c ?? []).forEach(meta);
    for (const id of x.gone ?? []) {
      const c = st.chats.get(id);
      if (c) empty(c), st.chats.delete(id), keep(c);
      if (st.open === id) st.open = null;
    }
  } else if (x.k === 'rm') {
    const c = st.chats.get(x.c);
    if (!c) return;
    if (x.all) return empty(c);
    const gone = new Set(x.m);
    c.msgs.filter((m) => gone.has(m.id)).forEach((m) => drop(c, m));
  } else if (x.k === 'aud') {
    st.aud = { ids: x.ids ?? [], share: x.share !== false, hid: x.hid ?? [] };
    dirty.add('sync');
    news('status');
  } else if (x.k === 'do') {
    const c = st.chats.get(x.c);
    if (c || !x.c) apply(c, x.a, x.v, x);
  } else if (x.k === 'star') {
    const ids = new Set(x.m);
    for (const c of st.chats.values()) for (const m of c.msgs) if (ids.has(m.id)) (m.st = x.on === true), keep(c, m);
  } else if (x.k === 'saved') onSaved(x);
  else if (x.k === 'set') st.rr = x.rr !== false, dirty.add('sync');
}

/** What was done with a chat, here or on my other computer. The phone does the same with its own. */
function apply(c, a, v, x = {}) {
  const ids = new Set(x.m ?? []);
  if (a === 'rr') return (st.rr = v === true), dirty.add('sync');
  if (a === 'me') return v.name && ((st.me.name = v.name), dirty.add('sync'));
  if (!c) return;
  if (a === 'mute') v ? (c.mute = v) : delete c.mute;
  else if (a === 'fav') c.fav = v;
  else if (a === 'top') c.pinned = v;
  else if (a === 'arch') c.archived = v;
  else if (a === 'dis') c.dis = v;
  else if (a === 'theme') v === null ? delete c.tp : (c.tp = v);
  else if (a === 'list') c.ls = [...new Set([...(c.ls ?? []).filter((n) => n !== x.n), ...(v ? [x.n] : [])])];
  else if (a === 'unread') c.unread = Math.max(1, c.unread ?? 0);
  else if (a === 'star') c.msgs.filter((m) => ids.has(m.id)).forEach((m) => ((m.st = v), keep(c, m)));
  else if (a === 'rm') c.msgs.filter((m) => ids.has(m.id)).forEach((m) => drop(c, m));
  else if (a === 'clear') empty(c);
  else if (a === 'lock') (c.hide = 1), empty(c), st.open === c.id && (st.open = null);
  else if (a === 'del') empty(c), st.chats.delete(c.id), st.open === c.id && (st.open = null);
  keep(c);
}
export function act(c, a, v, x = {}) {
  if (a === 'mute') again(() => api('PUT', '/v1/mutes', { peer: c.peer ?? c.gid, until: v < 0 ? 253370764800000 : v || null }));
  note({ k: 'do', a, ...(c ? { c: c.id } : {}), v, ...x });
  apply(c, a, v, x);
  changed();
}
export async function block(c, on) {
  await api(on ? 'PUT' : 'DELETE', `/v1/blocks/${c.peer}`);
  on ? (c.blk = 1) : delete c.blk;
  keep(c);
  note({ k: 'do', a: 'blk', u: c.peer, v: on });
  changed();
}
export async function report(c, also) {
  await api('POST', '/v1/reports', { user: c.peer, reason: 'spam', evidence: also ? c.msgs.filter((m) => !m.me && !m.dl && m.k !== 4).slice(-5).map((m) => m.t) : [] });
}
export async function newGroup(name, ids) {
  const g = (await api('POST', '/v1/groups', { name, members: ids })).group, c = await group(g.id, true);
  changed();
  return c;
}
export async function addTo(c, ids) {
  await api('POST', `/v1/groups/${c.gid}/members`, { add: ids });
  await group(c.gid, true);
  changed();
}
export async function leave(c) {
  await api('DELETE', `/v1/groups/${c.gid}/members/${st.me.id}`);
  c.left = true;
  keep(c);
  changed();
}
/** Someone by their number or @username. */
export async function person({ username, countryCode, number }) {
  const id = username ? (await api('GET', `/v1/users/find?u=${encodeURIComponent(username)}`)).user.id : (await api('POST', '/v1/web/person', { countryCode, number })).id;
  return chatWith(id);
}
/** Someone new for my phone's contacts; `on`: they are on BAATLY, and this is the chat with them. */
export async function savePerson(name, { countryCode, number }, keepIt) {
  let c = null;
  try {
    c = await person({ countryCode, number });
  } catch (e) {
    if (e.status !== 404) throw e;
  }
  if (keepIt) note({ k: 'do', a: 'contact', v: { name, phone: `${countryCode}${number}` } });
  if (c && keepIt && !isMe(c)) {
    st.people[c.peer] = c.name = name;
    c.initials = initials(name);
    dirty.add('people');
    keep(c);
    changed();
  }
  return c;
}
export const linksOf = async (c) => (await api('GET', `/v1/groups/${c.gid}/links`)).links;
export const newLink = async (c) => (await api('POST', `/v1/groups/${c.gid}/links`, {})).links;
export const endLink = async (c, code) => (await api('DELETE', `/v1/groups/${c.gid}/links/${code}`)).links;
export const chatOfGroup = (gid) => [...st.chats.values()].find((c) => c.gid === gid);
export const about = async (id) => (await api('GET', `/v1/users/${id}`)).user;
/** Every member of a group, as shown there. */
export const members = async (c) => (await api('GET', `/v1/groups/${c.gid}`)).group.members;
export async function saveMe(x) {
  const { user } = await api('PATCH', '/v1/me', x);
  act(null, 'me', { name: user.name, about: user.about });
  return user;
}
export async function savePrivacy(v) {
  const { privacy } = await api('PUT', '/v1/me/privacy', { privacy: v });
  note({ k: 'do', a: 'priv', v: privacy });
  return privacy;
}

/** A chat as it is on the phone now. */
function meta(j) {
  if (!j || typeof j.id !== 'string') return;
  const old = st.chats.get(j.id) ?? [...st.chats.values()].find((c) => (j.gid && c.gid === j.gid) || (j.peer && c.peer === j.peer));
  const { msgs: _, ...x } = j;
  if (!x.gid && x.pv === undefined && old?.pv) x.pv = old.pv;
  const c = { ...x, unread: j.unread ?? old?.unread ?? 0, msgs: old?.msgs ?? [], ...(old ? { names: old.names, as: old.as, at2: old.at2, typing: old.typing, presence: old.presence } : {}) };
  if (old && old.id !== c.id) st.chats.delete(old.id), dirty.add(`c:${old.id}`);
  st.chats.set(c.id, c);
  if (closed(c)) {
    if (st.open === c.id && c.hide) st.open = null;
    empty(c);
  }
  keep(c);
  return c;
}

async function onSync(ev) {
  let blob;
  try {
    blob = await bytes(`/v1/web/sync/${ev.n}`);
  } catch (e) {
    if (e.status !== 404) throw e; // offline: later
  }
  if (blob) {
    const j = JSON.parse(new TextDecoder().decode(await C.gunzip(await C.unlock(blob, sk))));
    const put = (c, l) => {
      if (!c || closed(c) || !Array.isArray(l)) return;
      const have = new Set(c.msgs.map((m) => m.id));
      const fresh = l.filter((m) => safeId(m?.id) && typeof m.at === 'number' && !have.has(m.id));
      fresh.forEach((m) => keep(c, m));
      c.msgs = [...c.msgs, ...fresh].sort((a, b) => a.at - b.at);
    };
    if (ev.n === 0) {
      st.rr = j.rr !== false;
      st.people = { ...j.people };
      dirty.add('people');
      for (const x of j.chats ?? []) {
        // What came in meanwhile is counted here already, and may be in there too.
        const since = [...st.chats.values()].find((c) => c.id === x.id || (x.peer && c.peer === x.peer))?.unread ?? 0;
        const c = meta(x);
        const before = new Set((x.msgs ?? []).map((m) => m.id));
        if (c && since) c.unread = (x.unread ?? 0) + c.msgs.filter((m) => !m.me && !before.has(m.id)).length;
        put(c, x.msgs);
      }
    } else for (const [id, l] of Object.entries(j.m ?? {})) put(st.chats.get(id), l);
  }
  if (ev.n === 0) (st.loaded = true), lookAll(true);
  st.sync = { n: Math.max(st.sync.n, ev.n + 1), of: ev.of };
  dirty.add('sync');
  await flush();
  await api('DELETE', `/v1/web/sync/${ev.n}`).catch(() => {});
}

const line = (ev, c) => {
  const who = nameOf(ev.actor, c), t = ev.targets ?? [], names = t.map((x) => nameOf(x, c)).join(', '), be = t.includes(st.me.id) || t.length > 1 ? 'are' : 'is';
  return {
    created: `${who} created group "${ev.name ?? c.name}"`, added: `${who} added ${names}`, joined: `${names} joined using an invite link`, removed: `${who} removed ${names}`, left: `${names} left`,
    renamed: `${who} changed the group name to "${ev.name}"`, about: `${who} changed the group description`, photo: `${who} changed this group's icon`, photo_removed: `${who} deleted this group's icon`,
    admin: `${names} ${be} now an admin`, unadmin: `${names} ${be} no longer an admin`, number: ev.actor === st.me.id ? null : `${who} changed their phone number`,
    send_messages: ev.value === 'admins' ? `${who} allowed only admins to send messages` : `${who} allowed all members to send messages`,
  }[ev.action];
};

const presenceText = (d) => {
  if (d.online) return 'online';
  if (typeof d.lastSeen !== 'number') return '';
  const t = new Date(d.lastSeen), day = (x) => new Date(x).toDateString();
  const at = t.toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
  return 'last seen ' + (day(t) === day(now()) ? `today at ${at}` : day(t) === day(now() - 86400_000) ? `yesterday at ${at}` : t.toLocaleDateString());
};

const HANDLE = {
  msg: onMessage,
  receipt,
  status: (ev) => news('status', ev),
  status_view: (ev) => news('status', ev),
  channel: (ev) => news('channel', ev),
  self: onSelf,
  sync: onSync,
  async group(ev) {
    const c = await group(ev.group, true);
    const t = c && !closed(c) && line(ev, c);
    if (t && !find(c, 'sys_' + ev.id)) add(c, { id: 'sys_' + ev.id, t, at: ev.at, k: 4 });
  },
  profile(ev) {
    const known = peers.delete(ev.user) || chatOf(ev.user);
    if (known) lookUp([ev.user]).then(changed, () => (lookedAt = 0));
  },
  number: (ev) => void peers.delete(ev.user),
  presence(ev) {
    for (const c of st.chats.values()) if (c.peer === ev.user) c.presence = presenceText(ev);
  },
  typing: (ev) => typing(ev, ev.typing !== false),
  typing_stop: (ev) => typing(ev, false),
};
function typing(ev, on) {
  const c = [...st.chats.values()].find((x) => (ev.group ? x.gid === ev.group : x.peer === ev.from));
  if (!c) return;
  c.typing ??= {};
  if (on) {
    const t = (c.typing[ev.from] = Date.now());
    setTimeout(() => c.typing?.[ev.from] === t && (delete c.typing[ev.from], onChange()), 7000);
  } else delete c.typing[ev.from];
}

// ------------------------------------------------------------------ calls
let callsAt = 0; // the newest call that is in the chats here
export const chatOf = (id) => [...st.chats.values()].find((c) => c.peer === id);
export const inView = () => inFront();
/** Why they call: sealed by their phone for me. */
export async function whyCall(from, note) {
  try {
    const j = (await C.open(mine, note, (await peer(from)).key))?.ca, n = (k, max) => Math.max(0, Math.min(max, Number(j?.[k]) || 0));
    return [String(j?.r ?? '').replace(/\s+/g, ' ').trim().slice(0, 120), n('m', 600) && `about ${n('m', 600)} min`, ['', 'Important', 'Urgent'][n('p', 2)]].filter(Boolean).join(', ');
  } catch {
    return '';
  }
}
/** The calls that are over, whichever of my devices had them, go into their chats. */
let calling = null;
export const syncCalls = () => (calling ??= readCalls().catch(() => {}).finally(() => (calling = null)));
async function readCalls() {
  if (!st.me || !st.loaded) return;
  const { calls } = await api('GET', `/v1/calls/recent?since=${(callsAt || now() - 10 * 60_000) - 120_000}`);
  for (const x of calls.reverse()) {
    callsAt = Math.max(callsAt, x.created_at);
    const me = x.caller === st.me.id, c = await direct(me ? x.callee : x.caller), id = 'call-' + x.id;
    if (closed(c) || !safeId(id) || find(c, id)) continue;
    const dur = x.status === 'ended' && x.answered_at && x.ended_at ? Math.round((x.ended_at - x.answered_at) / 1000) : 0, missed = x.status !== 'ended';
    add(c, { id, t: x.video ? 'Video call' : 'Voice call', me, at: x.created_at, k: 10, s: 3, md: { cid: x.id, v: x.video, missed, dur } });
    if (missed && !me && x.status === 'missed' && !(st.open === c.id && inFront())) (c.unread = (c.unread ?? 0) + 1), keep(c);
  }
  dirty.add('sync');
  changed();
}

// ------------------------------------------------------------------ connection
let began = 0;
let ws, running = false, tries = 0, heard = 0, retry;
const queue = [], known = new Set();
let pumping = false;

export function start() {
  running = true;
  began = Date.now();
  connect();
}
export function stop() {
  running = false;
  clearTimeout(retry);
  ws?.close();
  ws = null;
  queue.length = 0;
  known.clear();
  st.online = false;
}

function connect() {
  if (!running) return;
  clearTimeout(retry);
  const w = (ws = new WebSocket(`${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}/v1/ws`));
  w.onopen = () => {
    if (w !== ws) return;
    tries = 0;
    heard = Date.now();
    st.online = true;
    lastSeen = null;
    tellSeen();
    onChange();
    phone.back();
    fetchInbox().then(() => (resend(), watch(), lookAll()), () => {});
  };
  w.onmessage = (e) => {
    heard = Date.now();
    if (e.data === 'pong') return;
    let ev;
    try {
      ev = JSON.parse(e.data);
    } catch {
      return;
    }
    if (ev.type === 'signed_out') return void out('phone');
    if (ev.type === 'ack') return acks.get(ev.rid)?.(ev.ok === true);
    if (ev.type === 'send_failed') return refused(ev);
    if (ev.type === 'call' || ev.type === 'gcall') return phone.event(ev); // a call waits for nothing else
    take([ev]);
  };
  w.onclose = () => {
    if (w !== ws) return;
    st.online = false;
    onChange();
    if (!running) return;
    // A refused connection doesn't say why: ask, in case the login has ended.
    if (tries++ === 1) api('GET', '/v1/me').catch(() => {});
    retry = setTimeout(connect, Math.min(30_000, 1000 * 2 ** Math.min(tries, 5)) * (0.7 + Math.random() * 0.6));
  };
}
setInterval(() => {
  if (!running || ws?.readyState !== 1) return;
  if (Date.now() - heard > 45_000 && document.visibilityState === 'visible') return ws.close();
  ws.send('ping');
}, 15_000);
addEventListener('online', () => running && !st.online && connect());

async function fetchInbox() {
  for (let after = ''; running; ) {
    const d = await api('GET', `/v1/inbox?limit=500${after ? `&after=${encodeURIComponent(after)}` : ''}`);
    take(d.events);
    if (!(after = d.next)) return;
  }
}

function take(evs) {
  for (const ev of evs) {
    if (ev.id && known.has(ev.id)) continue;
    if (ev.id) known.add(ev.id);
    queue.push(ev);
  }
  pump();
}
async function pump() {
  if (pumping) return;
  pumping = true;
  try {
    while (queue.length && running) {
      const now = queue.splice(0, 50), ok = [];
      for (const ev of now) {
        try {
          await HANDLE[ev.type]?.(ev);
          if (ev.id) ok.push(ev.id);
        } catch (e) {
          // No connection: it is still on the server. Anything else won't get better by trying again.
          if (e instanceof ApiError && (e.status === 0 || e.status >= 500 || e.status === 429 || e.status === 401)) {
            if (ev.id) known.delete(ev.id);
            setTimeout(() => running && st.online && fetchInbox().catch(() => {}), 5000);
          } else {
            console.warn('skipped', ev.type, e?.name);
            if (ev.id) ok.push(ev.id);
          }
        }
      }
      changed();
      if (!ok.length) continue;
      await flush(); // on disk before the server lets go of it
      await api('POST', '/v1/inbox/ack', { ids: ok }).catch(() => ok.forEach((id) => known.delete(id)));
      if (known.size > 5000) known.clear();
    }
  } catch (e) {
    console.warn('not saved', e?.name);
    setTimeout(() => known.clear(), 1000);
  } finally {
    pumping = false;
  }
}

// ------------------------------------------------------------------ in front of me
let lastSeen = null;
let front = false; // in the desktop app, which knows better
const inFront = () => (window.baatly ? front : document.visibilityState === 'visible' && document.hasFocus());
function tellSeen() {
  const on = inFront();
  if (on === lastSeen || ws?.readyState !== 1) return;
  lastSeen = on;
  ws.send(JSON.stringify({ type: 'seen', on }));
}
for (const e of ['visibilitychange', 'focus', 'blur']) (e === 'visibilitychange' ? document : window).addEventListener(e, () => (tellSeen(), readNow(), watch()));

window.baatly?.onFront((on) => {
  if (on === front) return;
  front = on;
  tellSeen();
  readNow();
  watch();
  phone.front?.(on);
});

let watched = 0;
/** Who I talk to: online, typing. */
async function watch() {
  const c = st.chats.get(st.open);
  if (!c?.peer || isMe(c) || !st.online || !inFront()) return;
  watched = Date.now();
  try {
    c.presence = presenceText(await api('POST', `/v1/users/${c.peer}/presence`, {}));
    onChange();
  } catch {}
}
setInterval(() => running && Date.now() - watched > 110_000 && watch(), 30_000);

export function openChat(id) {
  st.open = id;
  const c = st.chats.get(id);
  readNow();
  onChange();
  if (c?.peer) watch();
  if (c?.gid && !c.hide) group(c.gid, !c.names).then(() => onChange(), () => {});
}

/** The open chat is being read. */
function readNow() {
  const c = st.chats.get(st.open);
  if (inFront()) markRead(c);
}
export function markRead(c) {
  if (!c?.unread || !running || c.reading) return;
  const n = c.unread;
  c.unread = 0;
  keep(c);
  changed();
  const unread = c.msgs.filter((m) => !m.me && m.k !== 4).slice(-n);
  if (st.rr && !closed(c)) {
    const by = Map.groupBy ? Map.groupBy(unread, (m) => m.f ?? c.peer) : unread.reduce((a, m) => a.set(m.f ?? c.peer, [...(a.get(m.f ?? c.peer) ?? []), m]), new Map());
    for (const [to, l] of by) if (to) again(() => quick('/v1/receipts', { to, msgIds: l.map((m) => m.id), status: 'read', ...(c.gid ? { group: c.gid } : {}) }));
  }
  note({ k: 'read', c: c.id });
}

/** A few tries, for small things nobody waits for. */
async function again(f, n = 4) {
  for (let i = 0; i < n; i++) {
    try {
      return await f();
    } catch (e) {
      if (e.status && e.status < 500 && e.status !== 429) return;
      await new Promise((r) => setTimeout(r, 1500 * 2 ** i));
    }
  }
}
let notes = Promise.resolve(); // one after the other: a message before the edit of it
const note = (x) => (notes = notes.then(() => tellPhone(x)).catch(() => {}));
const tellPhone = async (x) => {
  const body = await C.seal(mine, x, mine.pub);
  if (body.length < 120_000) return again(() => api('POST', '/v1/self', { body }), 6);
};

let typed = 0, typedIn = null;
export function typingIn(c, on) {
  if (isMe(c) || (!on && !typedIn)) return;
  if (on && typedIn === c.id && Date.now() - typed < 3000) return;
  typed = Date.now();
  typedIn = on ? c.id : null;
  (c.gid ? api('POST', `/v1/groups/${c.gid}/typing`, { typing: on }) : api('POST', '/v1/typing', { to: c.peer, typing: on })).catch(() => {});
}

// ------------------------------------------------------------------ sending
async function post(c, id, payload, silent) {
  if (isMe(c)) {
    // Nobody else gets it: it goes to my phone, and to my other computer.
    const x = { k: 'out', id, u: c.peer, p: payload, ...(silent ? { s: 1 } : {}) };
    if ((await C.seal(mine, x, mine.pub)).length >= 120_000) throw new ApiError(413, 'TOO_LARGE', 'This message is too long.');
    if (!(await tellPhone(x))) throw new ApiError(0, 'OFFLINE', OFFLINE);
    return;
  }
  const flags = silent ? { silent: true } : {};
  if (c.gid) {
    const g = await group(c.gid);
    if (!g || g.left) throw new ApiError(403, 'NOT_IN_GROUP', "You're not in this group any more");
    const to = g.mem.filter((u) => u !== st.me.id), used = {};
    const missing = to.filter((u) => !peers.get(u)?.key);
    if (missing.length) await lookUp(missing);
    const give = async (l) => {
      const bodies = {};
      await Promise.all(l.map(async (u) => {
        const k = peers.get(u)?.key;
        if (k) (used[u] = C.b64u(k)), (bodies[u] = await C.seal(mine, payload, k));
      }));
      if (l.length) await quick(`/v1/groups/${c.gid}/messages`, { msgId: id, bodies, ...flags, ...(silent ? { control: true } : {}) });
    };
    await give(to);
    // Someone has a new phone, or has just joined: once more, for them.
    if (Date.now() - (c.at2 ?? 0) > 60_000)
      again(async () => {
        const now = await group(c.gid, true);
        await give((now?.mem ?? []).filter((u) => u !== st.me.id && peers.get(u)?.key && C.b64u(peers.get(u).key) !== used[u]));
      });
  } else {
    const known = await peer(c.peer), { key } = known.key ? known : await peer(c.peer, 0);
    if (!key) throw new ApiError(400, 'NO_KEY', "Their phone can't receive messages yet.");
    await quick('/v1/messages', { to: c.peer, msgId: id, body: await C.seal(mine, payload, key), ...flags });
    // The key I had may be from their old phone. Asked after sending, so nobody waits for it.
    if (Date.now() - (peers.get(c.peer)?.at ?? 0) > 60_000)
      again(async () => {
        const fresh = (await peer(c.peer, 0)).key;
        if (fresh && C.b64u(fresh) !== C.b64u(key)) await quick('/v1/messages', { to: c.peer, msgId: id, body: await C.seal(mine, payload, fresh), ...flags });
      });
  }
  note({ k: 'out', id, ...(c.gid ? { g: c.gid } : { u: c.peer }), p: payload, ...(silent ? { s: 1 } : {}) });
}

const acks = new Map();
/** Over the open connection it is there in a moment; a request of its own takes most of a second. */
async function quick(path, body) {
  const w = ws;
  if (w?.readyState === 1 && st.online) {
    const rid = C.newId();
    const ok = await new Promise((done) => {
      acks.set(rid, done);
      setTimeout(() => done(false), 2500);
      w.send(JSON.stringify({ type: 'send', rid, path, body }));
    });
    acks.delete(rid);
    if (ok) return;
  }
  return api('POST', path, body);
}
const lanes = new Map(); // messages of one chat go out in the order they were written
function deliver(c, m) {
  if (m.busy) return;
  m.busy = true;
  delete m.err;
  delete m.late;
  const slow = setTimeout(() => m.s || ((m.late = true), onChange()), 6000);
  const file = m.file && !m.md.id ? sendFile(m) : null;
  file?.catch(() => {});
  const job = (lanes.get(c.id) ?? Promise.resolve()).then(async () => {
    try {
      if (file) await file;
      const ttl = m.x ? Math.round((m.x - m.at) / 1000) : 0;
      await post(c, m.id, { t: m.t, ts: m.at, ...(ttl ? { ttl } : {}), ...(m.md ? { md: m.md } : {}) });
      if (!m.s) m.s = isMe(c) ? 3 : 1;
      delete m.file;
    } catch (e) {
      // No internet: goes out by itself later.
      if (e.status && e.status !== 429 && e.status < 500) m.err = e.message;
      m.late = true;
    }
    clearTimeout(slow);
    m.busy = false;
    delete m.p;
    keep(c, m);
    changed();
  });
  lanes.set(c.id, job);
}
function resend() {
  for (const c of st.chats.values())
    for (const m of c.msgs.slice(-200)) {
      if (!m.me || m.s || m.busy || m.err || m.k === 4 || m.dl) continue;
      if (KIND[m.md?.type] && !m.md.id && !m.md.bs && !m.file) {
        m.err = 'Not sent. Choose the file again.';
        keep(c, m);
      } else deliver(c, m);
    }
}
setInterval(() => st.online && resend(), 20_000);
/** Its tick now. With internet a message is on its way at once; the clock is for one that has to wait. */
export const tickOf = (m) => (!m.s && !m.late && !m.err && navigator.onLine && (st.online || Date.now() - began < 10_000) && !(m.file && !m.md?.stk) ? 1 : m.s ?? 0);
export const tryAgain = (c, m) => (deliver(c, m), changed());

export function send(c, text, md, file) {
  const last = c.msgs.at(-1)?.at ?? 0, at = Math.max(now(), last < now() + 60_000 ? last + 1 : 0);
  const m = { id: C.newId(), t: text, me: true, at, s: 0, ...(md ? { md, k: KIND[md.type] } : {}), ...(md?.dur ? { vs: md.dur } : {}), ...(c.dis > 0 ? { x: at + c.dis * 1000 } : {}) };
  if (file) m.file = file;
  if (c.archived) (c.archived = false), keep(c);
  add(c, m);
  typedIn = null;
  deliver(c, m);
  changed();
  return m;
}

async function sendFile(m) {
  const f = m.file, md = m.md;
  if (f.size > 2 * 1024 ** 3) throw new ApiError(413, 'TOO_LARGE', 'Files up to 2 GB can be sent.');
  if (!f.size) throw new ApiError(400, 'EMPTY', 'This file is empty.');
  const show = (n) => ((m.p = Math.min(1, n)), m.tell ? m.tell(m.p) : onChange());
  show(0);
  if (f.size <= 2 * C.PIECE) {
    const { key, blob } = await C.lock(await f.arrayBuffer());
    const { id } = await upload('POST', '/v1/media', blob, (n) => show(n / blob.length));
    Object.assign(md, { id, k: C.b64(key), size: f.size });
    return;
  }
  const key = C.random(32), n = Math.ceil(f.size / C.PIECE), box = await C.pieces(key);
  const { id, upload: u } = await api('POST', '/v1/media/big', { size: f.size + n * 16 });
  const parts = [], done = Array(n).fill(0);
  let next = 0;
  const lane = async () => {
    while (next < n) {
      const i = next++;
      const data = await box.lock(await f.slice(i * C.PIECE, (i + 1) * C.PIECE).arrayBuffer(), i);
      for (let t = 0; ; t++) {
        try {
          const r = await upload('PUT', `/v1/media/big/${id}/${i + 1}?u=${encodeURIComponent(u)}`, data, (x) => ((done[i] = x), show(done.reduce((a, b) => a + b, 0) / f.size)));
          parts.push({ n: i + 1, etag: r.etag });
          break;
        } catch (e) {
          if (t > 4 || (e.status >= 400 && e.status < 500 && e.status !== 429)) throw e;
          await new Promise((r) => setTimeout(r, 1000 * 2 ** t));
        }
      }
    }
  };
  await Promise.all([lane(), lane(), lane()]);
  await api('POST', `/v1/media/big/${id}/done`, { upload: u, parts });
  Object.assign(md, { id, k: C.b64u(key), cv: 2, cs: C.PIECE, size: f.size });
}

/** The server took it, and then couldn't pass it on. */
function refused(ev) {
  for (const c of st.chats.values()) {
    const m = c.msgs.findLast((x) => x.me && x.id === ev.msgId);
    if (!m) continue;
    m.s = 0;
    m.err = { ADMINS_ONLY_MESSAGES: 'Only admins can send messages to this group.', SLOW_MODE: 'Slow mode is on. Wait a little before the next message.', NOT_IN_GROUP: "You're not in this group any more." }[ev.error] ?? 'Not sent.';
    keep(c, m);
    changed();
  }
}

export function react(c, m, e) {
  const gone = m.r === e || !e;
  gone ? delete m.r : (m.r = e);
  keep(c, m);
  changed();
  post(c, C.newId(), { rx: { m: m.id, e: gone ? '' : e }, ts: now() }, !!c.gid || gone).catch(() => {});
}
export const young = (m) => m.me && !m.dl && m.s > 0 && now() - m.at < 5 * 60_000;
export async function edit(c, m, t) {
  await post(c, C.newId(), { edit: { id: m.id, t }, ts: now() }, true);
  m.t = t;
  m.md = { ...m.md, ed: true };
  keep(c, m);
  changed();
}
export async function deleteForAll(c, m) {
  const media = m.md?.id;
  await post(c, C.newId(), { del: m.id, ts: now() }, true);
  await again(() => api('POST', '/v1/messages/recall', { msgId: m.id, ...(c.gid ? { group: c.gid } : { to: [c.peer] }), media: media ? [media] : [] }));
  wipe(m);
  keep(c, m);
  changed();
}
export function giveUp(c, m) {
  drop(c, m);
  changed();
}

// Messages that disappear do so here too.
setInterval(() => {
  const t = now();
  let n = 0;
  for (const c of st.chats.values())
    for (const m of c.msgs.filter((m) => m.x && m.x < t)) n++, drop(c, m);
  if (n) changed();
}, 10_000);

// ------------------------------------------------------------------ stories
// One key for each story, sealed for everyone who may see it (lib/data/status_service.dart).
const bodies = new Map(); // id -> promise of what is in it
export async function stories() {
  const [a, b] = await Promise.all([api('GET', '/v1/status/mine'), api('GET', '/v1/status/feed')]);
  const own = a.statuses.map((x) => ({ ...x, me: true, at: x.created_at })), by = new Map(), hid = new Set(st.aud?.hid ?? []);
  for (const x of b.statuses) {
    // Someone whose chat is locked on the phone isn't named here either.
    if (!x.x25519 || hid.has(x.owner_id) || chatOf(x.owner_id)?.hide) continue;
    if (!by.has(x.owner_id)) by.set(x.owner_id, []);
    by.get(x.owner_id).push({ ...x, at: x.created_at });
    if (x.name && !st.people[x.owner_id] && !peers.has(x.owner_id)) peers.set(x.owner_id, { key: C.unb64(x.x25519), name: x.name, ver: 0, at: 0 });
  }
  const others = [...by].map(([id, l]) => ({ id, l, seen: l.every((x) => x.viewed) }));
  for (const id of bodies.keys()) if (!own.some((x) => x.id === id) && !b.statuses.some((x) => x.id === id)) bodies.delete(id);
  return { own, others: others.sort((x, y) => y.l.at(-1).at - x.l.at(-1).at) };
}
export function story(x) {
  if (!bodies.has(x.id)) {
    const job = (async () => {
      const { k } = await C.open(mine, x.sealed, x.me ? mine.pub : C.unb64(x.x25519));
      const p = JSON.parse(new TextDecoder().decode(await C.unlock(C.unb64((await api('GET', `/v1/status/${x.id}/body`)).body), C.unb64(k))));
      if (p.type === 'video' && !(p.v?.id && p.v.size < 400 * 1024 * 1024)) return { ...p, type: 'text' };
      return p.type === 'photo' || p.type === 'video' ? { ...p, img: undefined, url: URL.createObjectURL(new Blob([C.unb64(p.img)], { type: 'image/jpeg' })) } : p;
    })();
    job.catch(() => bodies.delete(x.id));
    bodies.set(x.id, job);
  }
  return bodies.get(x.id);
}
const named = () => {
  if (!st.aud) throw new ApiError(400, 'NO_AUDIENCE', 'Open BAATLY on your phone once, so this computer knows who may see your status.');
};
/** Goes to exactly the people the phone named, and to nobody when it hasn't named any yet. */
export async function postStory(p, media) {
  named();
  const { key, blob } = await C.lock(new TextEncoder().encode(JSON.stringify(p)));
  const want = st.aud.ids.filter((id) => id !== st.me.id), missing = want.filter((id) => !peers.get(id)?.key);
  if (missing.length) await lookUp(missing);
  const k = { k: C.b64(key) }, keys = { [st.me.id]: await C.seal(mine, k, mine.pub) };
  await Promise.all(want.map(async (id) => {
    const to = peers.get(id)?.key;
    if (to) keys[id] = await C.seal(mine, k, to);
  }));
  await api('POST', '/v1/status', { body: C.b64(blob), keys, allowShare: st.aud.share, media });
  return Object.keys(keys).length - 1;
}
/** `film`: { file, from, to, all, mute, w, h, img, caption }, times in seconds. `at`: how far it is, 0..1. */
export async function postFilm(film, at) {
  named();
  const { small } = await import('./film.js');
  const file = await small(film, (n) => at(n * 0.6));
  const v = await sendPhoto(file, { mime: file.type, dur: Math.round((film.to - film.from) * 1000), w: film.w, h: film.h }, (n) => at(0.6 + n * 0.4));
  return postStory({ type: 'video', text: 'Video status. Update BAATLY to watch it.', bg: 0xffc8553d, caption: film.caption, img: film.img, v }, v.id);
}
/** A photo for a channel: its key goes with the post, which anyone may read. */
export async function sendPhoto(file, md, at) {
  const m = { file, md, tell: at };
  await sendFile(m);
  return m.md;
}
export const inGroup = async (gid) => {
  const c = await group(gid, true);
  changed();
  return c;
};

// ------------------------------------------------------------------ files and photos
const files = new Map(); // message id -> { url, size }
const coming = new Map();
/** Only what a browser shows as a picture, a sound or a film. Everything else is just bytes to save. */
const SHOWN = /^(image\/(jpeg|png|gif|webp|avif|bmp)|video\/(mp4|webm|quicktime|3gpp)|audio\/(mp4|aac|mpeg|ogg|webm|wav|x-m4a|amr))$/;
export const typeOf = (md) => {
  const t = String(md?.mime ?? '').split(';')[0].toLowerCase();
  if (SHOWN.test(t)) return t === 'audio/x-m4a' ? 'audio/mp4' : t;
  return { image: 'image/jpeg', video: 'video/mp4', voice: 'audio/mp4' }[md?.type] ?? 'application/octet-stream';
};
export const ready = (m) => (m.md?.stk && built(m.md.bs)) || files.get(m.id)?.url;
/** One of BAATLY's own stickers, which are here too. The name comes from someone else: only exactly this form. */
const built = (f) => {
  if (typeof f !== 'string' || f.length > 60) return null;
  const at = /^\d\d_[a-z_]+_\d\.webp$/.test(f) ? 'still' : /^motion_\d\d?_\d\.webp$/.test(f) ? 'motion' : /^(baatu|lyra|together)_\d\d\.webp$/.test(f) ? 'duo' : null;
  return at && `/stickers/${at}/${f}`;
};
export const stickerUrl = built;
export function fetchFile(m) {
  if (files.has(m.id)) return Promise.resolve(files.get(m.id).url);
  if (coming.has(m.id)) return coming.get(m.id);
  const job = (async () => {
    const md = m.md;
    let blob = m.file;
    if (!blob && !md?.id) throw new ApiError(404, 'GONE', 'This file is only on your phone.');
    if (!blob && md.cv === 2) {
      const box = await C.pieces(C.unb64(md.k)), cs = md.cs ?? C.PIECE, n = Math.ceil(md.size / cs), got = [];
      let next = 0, have = 0;
      const lane = async () => {
        while (next < n) {
          const i = next++, from = i * (cs + 16), len = Math.min(cs, md.size - i * cs) + 16;
          got[i] = new Blob([await box.unlock(await bytes(`/v1/media/${md.id}`, `bytes=${from}-${from + len - 1}`), i)]);
          m.p = ++have / n;
          onChange();
        }
      };
      await Promise.all([lane(), lane(), lane()]);
      blob = new Blob(got, { type: typeOf(md) });
    } else if (!blob) {
      m.p = 0;
      onChange();
      blob = new Blob([await C.unlock(await bytes(`/v1/media/${md.id}`), C.unb64(md.k))], { type: typeOf(md) });
    }
    const url = URL.createObjectURL(blob.slice(0, blob.size, typeOf(md)));
    files.set(m.id, { url });
    if (files.size > 150) {
      const [k, f] = files.entries().next().value;
      if (k !== m.id) URL.revokeObjectURL(f.url), files.delete(k);
    }
    return url;
  })().finally(() => {
    coming.delete(m.id);
    if (!m.me || m.s) delete m.p;
    onChange();
  });
  coming.set(m.id, job);
  return job;
}

const faces = new Map(); // `<id>:<version>` -> url | null | promise
/** A profile or group photo: its address, or null for now. */
export function face(id, ver, isGroup, inGroup) {
  if (!ver) return null;
  const k = `ph:${inGroup ?? ''}${id}_${ver}`;
  const f = faces.get(k);
  if (f !== undefined) return typeof f === 'string' ? f : null;
  faces.set(k, null);
  (async () => {
    let b = await store.get(k);
    if (!b) {
      b = (await api('GET', isGroup ? `/v1/groups/${id}/photo` : `/v1/users/${id}/photo`)).photo;
      await store.write([[k, b]]);
    }
    faces.set(k, URL.createObjectURL(new Blob([C.unb64(b)], { type: 'image/jpeg' })));
    onChange();
  })().catch((e) => e.status !== 403 && e.status !== 404 && setTimeout(() => (faces.delete(k), onChange()), 20_000));
  return null;
}
/** The photo of a chat, or of a person there is no chat with. */
export const faceOf = (c) => (c.gid ? face(c.gid, c.pv, true) : (c.peer ?? c.id) ? face(c.peer ?? c.id, peers.get(c.peer ?? c.id)?.ver ?? c.pv) : null);
