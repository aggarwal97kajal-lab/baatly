import * as C from './crypto.js';
import * as core from './core.js';
import * as store from './store.js';
import * as calls from './calls.js';
import * as more from './more.js';
import * as updates from './updates.js';
import { ICONS } from './icons.js';
import { qrcode } from './qrcode.js';

const { st } = core;
const desk = window.baatly; // in the desktop app
const API_SITE = 'https://baatly-api.baatly.workers.dev';
const app = document.getElementById('app');

// ------------------------------------------------------------------ small things
const SVG = 'http://www.w3.org/2000/svg';
/** Everything goes in as text: nothing anyone writes can become part of the page. */
function h(tag, props = {}, ...kids) {
  const [name, ...cls] = tag.split('.');
  const e = document.createElement(name || 'div');
  if (cls.length) e.className = cls.join(' ');
  for (const [k, v] of Object.entries(props)) {
    if (v === undefined || v === null || v === false) continue;
    if (k.startsWith('on')) e.addEventListener(k.slice(2), v);
    else if (k === 'value' || k === 'checked') e[k] = v;
    else e.setAttribute(k, v === true ? '' : v);
  }
  e.append(...kids.flat(9).filter((x) => x !== null && x !== undefined && x !== false));
  return e;
}
function icon(name, size = 24, cls = '') {
  const s = document.createElementNS(SVG, 'svg');
  s.setAttribute('viewBox', '0 0 24 24');
  s.setAttribute('width', size);
  s.setAttribute('height', size);
  s.setAttribute('class', `i ${cls}`);
  s.setAttribute('aria-hidden', 'true');
  s.innerHTML = ICONS[name] ?? ''; // our own drawings
  return s;
}
const logo = (size) => h('img', { src: '/img/icon.svg', width: size, height: size, alt: '' });
const wait = (ms) => new Promise((r) => setTimeout(r, ms));
let toastTimer;
function toast(t) {
  const e = document.getElementById('toast');
  e.textContent = t;
  e.className = 'on';
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => (e.className = ''), 4200);
}
const why = (e) => (e instanceof core.ApiError ? e.message : 'Something went wrong. Please try again.');
const clock = (at) => new Date(at).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
const dayStart = (at) => new Date(at).setHours(0, 0, 0, 0);
function dayName(at) {
  const n = Math.round((dayStart(core.now()) - dayStart(at)) / 86400_000);
  if (n <= 0) return 'Today';
  if (n === 1) return 'Yesterday';
  if (n < 7) return new Date(at).toLocaleDateString([], { weekday: 'long' });
  return new Date(at).toLocaleDateString([], { day: 'numeric', month: 'long', year: 'numeric' });
}
const shortDay = (at) => (dayStart(at) === dayStart(core.now()) ? clock(at) : dayName(at).length < 10 ? dayName(at) : new Date(at).toLocaleDateString());
const size = (n) => (n > 1e9 ? `${(n / 1073741824).toFixed(2)} GB` : n > 1e6 ? `${(n / 1048576).toFixed(1)} MB` : `${Math.max(1, Math.round(n / 1024))} KB`);
const secs = (s) => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;

function dialog(...kids) {
  const d = h('dialog', { onclick: (e) => e.target === d && d.close() }, ...kids);
  d.addEventListener('close', () => d.remove());
  document.body.append(d);
  d.showModal();
  return d;
}
function ask(title, body, yes, bad) {
  return new Promise((ok) => {
    let said = false;
    const d = dialog(h('h2', {}, title), h('p', {}, body), h('div.do', {}, h('button.btn.soft', { onclick: () => d.close() }, 'Cancel'), h('button.btn' + (bad ? '.bad' : ''), { onclick: () => ((said = true), d.close()) }, yes)));
    d.addEventListener('close', () => ok(said));
  });
}
let menuNow;
function menu(at, items, top) {
  menuNow?.();
  const m = h('div.menu', { role: 'menu' }, top, items.filter(Boolean).map(([i, t, f, bad]) => h('button' + (bad ? '.bad' : ''), { role: 'menuitem', onclick: () => (close(), f()) }, icon(i, 22), t)));
  document.body.append(m);
  const r = at.getBoundingClientRect(), w = m.offsetWidth, t = m.offsetHeight;
  m.style.left = `${Math.max(8, Math.min(innerWidth - w - 8, r.right - w < 8 ? r.left : r.right - w))}px`;
  m.style.top = `${r.bottom + t + 8 > innerHeight ? Math.max(8, r.top - t - 4) : r.bottom + 4}px`;
  const close = () => {
    m.remove();
    menuNow = null;
    removeEventListener('pointerdown', away, true);
    removeEventListener('keydown', esc, true);
    at.focus?.();
  };
  const away = (e) => m.contains(e.target) || close();
  const esc = (e) => {
    if (e.key === 'Escape') return e.stopPropagation(), close();
    const l = [...m.querySelectorAll('button')], i = l.indexOf(document.activeElement);
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') e.preventDefault(), l[(i + (e.key === 'ArrowDown' ? 1 : -1) + l.length) % l.length].focus();
  };
  addEventListener('pointerdown', away, true);
  addEventListener('keydown', esc, true);
  menuNow = close;
  m.querySelector('button')?.focus();
}

// ------------------------------------------------------------------ logging in
const device = () => {
  if (window.baatly) return 'BAATLY for Windows';
  const u = navigator.userAgent;
  const b = /Edg\//.test(u) ? 'Edge' : /OPR\//.test(u) ? 'Opera' : /Firefox\//.test(u) ? 'Firefox' : /Chrome\//.test(u) ? 'Chrome' : /Safari\//.test(u) ? 'Safari' : 'Browser';
  const o = /Windows/.test(u) ? 'Windows' : /Android/.test(u) ? 'Android' : /iPhone|iPad/.test(u) ? 'iOS' : /Mac OS/.test(u) ? 'Mac' : /CrOS/.test(u) ? 'ChromeOS' : /Linux/.test(u) ? 'Linux' : '';
  return o ? `${b} on ${o}` : b;
};
let stay = true;
let turn = 0; // what is on screen now; whatever ran before stops

async function newLink(extra) {
  const pair = await C.pair();
  const l = await core.api('POST', '/v1/web/link', { pub: C.b64u(pair.pub), device: device(), ...(window.baatly ? { spot: 'desktop' } : {}), ...(extra ? await extra(pair) : {}) });
  return { ...l, pair, dead: Date.now() + l.until };
}
/** Until the phone says yes. True when logged in. */
async function claim(l, mine) {
  while (mine() && Date.now() < l.dead) {
    const t = Date.now();
    let r;
    try {
      r = await core.api('POST', '/v1/web/claim', { id: l.id, secret: l.secret, stay });
    } catch (e) {
      if (e.status === 404) return false;
      await wait(3000);
      continue;
    }
    if (r.ready) {
      turn++;
      loading();
      try {
        await core.begin(r.user, await C.openBox(l.pair, C.unb64(r.eph), C.unb64(r.box)), stay);
        core.start();
        render();
      } catch (e) {
        console.warn(e);
        await fetch('/v1/auth/logout', { method: 'POST', body: '{}' }).catch(() => {});
        await store.wipe().catch(() => {});
        login('Could not log in. Please try again.');
      }
      return true;
    }
    if (Date.now() - t < 1000) await wait(1500);
  }
  return false;
}

const APP = 'https://github.com/aggarwal97kajal-lab/baatly/releases/download/desktop/BAATLY-Setup.exe';
/** Really on Windows: a phone that asks for the desktop site says it is Linux. */
const windows = !desk && (navigator.userAgentData ? navigator.userAgentData.platform === 'Windows' : /Windows NT/.test(navigator.userAgent));
function frame(card) {
  return h('div.login', {},
    h('div.top', {}, h('span', {}, logo(38), desk ? 'BAATLY' : 'BAATLY Web'), h('button.link', { onclick: help }, 'Need help?')),
    h('div.mid', {},
      h(`div.duo${windows ? '.s' : ''}`, { 'aria-hidden': 'true' }, h('img', { src: '/img/baatu.webp', alt: '' }), h('img', { src: '/img/lyra.webp', alt: '' })),
      windows && h('div.get', {}, h('span', {}, icon('computer', 30)), h('div', {}, h('b', {}, 'Download BAATLY for Windows'), h('small', {}, 'Get calls and messages even with your browser closed.')), h('a.btn', { href: APP, onclick: () => toast('Downloading. Open the file when it is done.') }, 'Download', icon('download', 21))),
      h('main.card', {}, card),
      h('div.foot', {},
        h('div', {}, 'New to BAATLY? ', h('a', { href: `${API_SITE}/get`, rel: 'noopener' }, 'Get the app')),
        h('div.safe', {}, icon('lock', 16), 'Your messages are end-to-end encrypted'),
        h('div.law', {}, h('a', { href: `${API_SITE}/terms`, target: '_blank', rel: 'noopener' }, 'Terms'), ' & ', h('a', { href: `${API_SITE}/privacy`, target: '_blank', rel: 'noopener' }, 'Privacy Policy')))));
}
function help() {
  const d = dialog(h('h2', {}, 'Need help?'),
    h('ul', {},
      h('li', {}, 'You need the latest BAATLY on your phone. Update it if you see no Linked devices in Settings.'),
      h('li', {}, "Your camera won't scan? Tap Link with phone number instead, on your phone and here."),
      h('li', {}, 'Calls ring here and on your phone. Allow the microphone and notifications when your browser asks.'),
      h('li', {}, 'BAATLY works in one browser and one desktop app at a time. Linking a new one logs the old one out.'),
      h('li', {}, 'Chats loading slowly? Keep BAATLY open on your phone until they are here.')),
    h('div.do', {}, h('button.btn', { onclick: () => d.close() }, 'OK')));
}

function drawCode(text, says = 'QR code to log in') {
  const q = qrcode(0, 'M');
  q.addData(text);
  q.make();
  const n = q.getModuleCount();
  let d = '';
  for (let y = 0; y < n; y++) for (let x = 0; x < n; x++) if (q.isDark(y, x)) d += `M${x} ${y}h1v1h-1z`;
  const s = document.createElementNS(SVG, 'svg');
  s.setAttribute('viewBox', `0 0 ${n} ${n}`);
  s.setAttribute('class', 'code');
  s.setAttribute('shape-rendering', 'crispEdges');
  s.setAttribute('role', 'img');
  s.setAttribute('aria-label', says);
  const p = document.createElementNS(SVG, 'path');
  p.setAttribute('d', d);
  p.setAttribute('fill', '#2A211C');
  s.append(p);
  return s;
}
const stayBox = () => h('label.stay', {}, h('input', { type: 'checkbox', checked: stay, onchange: (e) => (stay = e.target.checked) }), h('span', {}, h('b', {}, desk ? 'Stay logged in on this computer' : 'Stay logged in on this browser'), h('small', {}, 'Turn this off on a shared computer')));

/** The QR code: a new one every 30 seconds, for a few minutes. */
async function login(note) {
  const me = ++turn, mine = () => me === turn;
  document.title = 'BAATLY Web';
  const tile = h('div.tile', {}), next = h('div.next', { 'aria-live': 'off' });
  app.replaceChildren(frame([
    h('div.say', {}, h('h1', {}, 'Scan to log in'),
      h('ol.steps', {}, ['Open BAATLY on your phone', 'Go to Settings, then Linked devices', 'Tap Link a device and scan'].map((x) => h('li', {}, x))),
      h('button.link.way', { onclick: byNumber }, 'Log in with phone number', icon('chevron_right', 21)), stayBox()),
    h('div.qr', {}, tile, next)]));
  if (note) toast(note);
  for (let i = 0; i < 6 && mine(); i++) {
    let l;
    try {
      l = await newLink();
    } catch (e) {
      if (!mine()) return;
      next.textContent = why(e);
      await wait(5000);
      i--;
      continue;
    }
    if (!mine()) return;
    tile.replaceChildren(drawCode(`baatly-web:1:${l.id}:${C.b64u(l.pair.pub)}`), h('span.mark', {}, logo(44)));
    claim(l, mine); // goes on for a while after the next code is here: it may be scanned right now
    for (let s = 30; s > 0 && mine(); s--) {
      next.replaceChildren(icon('sync', 18), `New code in ${s} second${s === 1 ? '' : 's'}`);
      await wait(1000);
    }
  }
  if (!mine()) return;
  turn++;
  tile.classList.add('old');
  tile.append(h('button.again', { onclick: () => login() }, 'Show a new code'));
  next.textContent = '';
}

const COUNTRIES = 'India 91,Australia 61,Bahrain 973,Bangladesh 880,Bhutan 975,Canada 1,France 33,Germany 49,Indonesia 62,Italy 39,Japan 81,Kuwait 965,Malaysia 60,Maldives 960,Nepal 977,Netherlands 31,New Zealand 64,Oman 968,Qatar 974,Saudi Arabia 966,Singapore 65,South Africa 27,Spain 34,Sri Lanka 94,Thailand 66,United Arab Emirates 971,United Kingdom 44,United States 1'.split(',').map((x) => [x.slice(0, x.lastIndexOf(' ')), x.slice(x.lastIndexOf(' ') + 1)]);

function byNumber() {
  turn++;
  const code = h('span', {}, '+91');
  const sel = h('select', { 'aria-label': 'Country', onchange: () => (code.textContent = '+' + COUNTRIES[sel.value][1]) }, COUNTRIES.map(([n], i) => h('option', { value: i }, n)));
  const num = h('input', { type: 'tel', autocomplete: 'tel-national', inputmode: 'numeric', 'aria-label': 'Phone number', maxlength: 18 });
  const bad = h('p.bad-text', { role: 'alert' }), go = h('button.btn', { type: 'submit' }, 'Next');
  const f = h('form', {
    onsubmit: async (e) => {
      e.preventDefault();
      const n = num.value.replace(/\D/g, '');
      if (n.length < 6) return (bad.textContent = 'Type your phone number.'), num.focus();
      bad.textContent = '';
      go.disabled = true;
      try {
        await showCode(COUNTRIES[sel.value][1], n);
      } catch (x) {
        bad.textContent = why(x);
      }
      go.disabled = false;
    },
  }, h('div.pill', {}, sel, icon('expand_more', 23)), h('div.pill', {}, code, num), go, bad);
  app.replaceChildren(frame(h('div.num', {}, h('h1', {}, 'Enter your phone number'), h('p', {}, 'The one you use on BAATLY'), f, h('button.link.way', { onclick: () => login() }, 'Log in with QR code', icon('chevron_right', 21)))));
  app.querySelector('.way').style.alignSelf = 'center';
  num.focus();
}

async function showCode(cc, number) {
  const me = ++turn, mine = () => me === turn;
  const code = C.newCode();
  const l = await newLink(async (p) => ({ tag: await C.tagOf(code, p.pub), countryCode: cc, number }));
  if (!mine()) return;
  app.replaceChildren(frame(h('div.num', {},
    h('h1', {}, 'Enter this code on your phone'),
    h('p', {}, `Linking +${cc} ${number.length === 10 ? number.slice(0, 5) + ' ' + number.slice(5) : number}, `, h('button.link', { onclick: byNumber }, 'edit')),
    h('div.code8', { role: 'text', 'aria-label': [...code].join(' ') }, [...code].map((c, i) => [i === 4 && h('i'), h('b', {}, c)])),
    h('ol.steps', {}, ['Open BAATLY on your phone', 'Go to Settings, then Linked devices', 'Tap Link a device', 'Tap Link with phone number instead'].map((x) => h('li', {}, x))),
    h('button.link.way', { onclick: () => login() }, 'Log in with QR code', icon('chevron_right', 21)))));
  app.querySelector('.way').style.alignSelf = 'center';
  if (!(await claim(l, mine)) && mine()) byNumber(), toast('That code is too old. Try again for a new one.');
}

// ------------------------------------------------------------------ loading
let loadBar, loadHint, loadAt;
function loading() {
  loadAt = Date.now();
  loadBar = h('i');
  loadHint = h('p.hint', { role: 'status' });
  app.replaceChildren(h('div.load', {}, logo(70), h('h1', {}, 'Loading your chats'), h('div.bar', {}, loadBar), h('div.safe', {}, icon('lock', 17), 'End-to-end encrypted'), loadHint, h('button.btn.soft', { onclick: () => core.out('me') }, 'Log out')));
  const t = setInterval(() => {
    if (!loadBar?.isConnected) return clearInterval(t);
    const s = (Date.now() - loadAt) / 1000;
    loadBar.style.width = `${Math.round(92 * (1 - Math.exp(-s / 6)))}%`;
    if (s > 15) loadHint.textContent = 'Open BAATLY on your phone and keep it open. Your chats come from there.';
  }, 300);
}

// ------------------------------------------------------------------ chats
let ui = null; // the parts of the chat screen
let find = '', archived = false, shown = 60, reply = null, atEnd = true;
const drafts = new Map(), rows = new Map(), bubbles = new Map();

const avatar = (c, cls = '') => {
  const url = core.face(c.gid ?? c.peer ?? c.id, c.pv, !!c.gid);
  return h(`div.av.c${(c.color ?? 0) % 7}${cls}`, { 'aria-hidden': 'true' }, url ? h('img', { src: url, alt: '' }) : c.initials || '?');
};
const CARD = { 4: '', 5: 'Poll', 6: 'Location', 7: 'Contact', 8: 'Event', 10: 'Call', 11: 'Checklist', 12: 'Hisaab', 13: 'Capsule', 14: 'Screen share' };
const plain = (t) => t.split('\n').filter((l) => !l.startsWith('↪ ')).join(' ').trim();
/** "Voice call, 4 min", "Missed video call", "No answer". */
function callWords(m) {
  const md = m.md ?? {}, what = md.v ? 'Video call' : 'Voice call', d = md.dur ?? 0;
  if (md.missed) return m.me ? `${what}, no answer` : `Missed ${what.toLowerCase()}`;
  return `${what}${d >= 60 ? `, ${Math.round(d / 60)} min` : d ? `, ${d} sec` : ''}`;
}
/** A message in a few words. */
function short(m, c) {
  if (m.dl) return 'This message was deleted';
  const md = m.md ?? {};
  if (md.once) return 'View once message';
  if (md.sp && !m.me && !m.shown) return 'Hidden message';
  if (m.k === 2) return md.stk ? 'Sticker' : md.gif ? 'GIF' : m.t.trim() ? `Photo: ${plain(m.t)}` : 'Photo';
  if (m.k === 9) return m.t.trim() ? `Video: ${plain(m.t)}` : 'Video';
  if (m.k === 1) return md.audio ? md.name ?? 'Audio' : `Voice message, ${secs(m.vs ?? 0)}`;
  if (m.k === 3) return md.name ?? 'Document';
  if (m.k === 10) return callWords(m);
  if (md.mention && !m.t) return 'Mentioned in a status';
  if (CARD[m.k]) return `${CARD[m.k]}${md.q || md.title || md.name ? `: ${md.q ?? md.title ?? md.name}` : ''}`;
  return plain(m.t);
}
function tick(m, s = 17) {
  if (!m.me || m.dl || m.k === 10) return null;
  const now = core.tickOf(m), i = m.err ? 'error' : ['schedule', 'done', 'done_all', 'done_all'][now];
  const e = icon(i, s, m.s === 3 ? 'read' : '');
  e.setAttribute('aria-hidden', 'false');
  e.setAttribute('role', 'img');
  e.setAttribute('aria-label', m.err ? 'Not sent' : ['Sending', 'Sent', 'Delivered', 'Read'][now]);
  return e;
}
const typingText = (c) => {
  const w = Object.keys(c.typing ?? {});
  return !w.length ? '' : c.gid ? `${core.nameOf(w[0], c)} is typing…` : 'typing…';
};

let due = false;
function render() {
  if (due) return;
  due = true;
  (document.hidden || desk ? (f) => setTimeout(f, document.hasFocus() ? 16 : 60) : requestAnimationFrame)(() => {
    due = false;
    if (!st.me) return;
    if (!st.loaded) return void (loadBar?.isConnected || loading());
    if (!ui?.root.isConnected) build();
    side();
    other();
    pane();
    calls.draw();
    const n = [...st.chats.values()].filter((c) => c.unread > 0 && !c.hide && !c.archived && !muted(c)).length;
    document.title = n ? `(${n}) BAATLY Web` : 'BAATLY Web';
    badge(n);
    ui.count.hidden = !n;
    ui.count.textContent = n > 99 ? '99+' : n;
    for (const id of told) st.chats.get(id)?.unread || (told.delete(id), calls.seenChat(id));
  });
}
/** The number on BAATLY's button in the taskbar. */
let badged = 0;
function badge(n) {
  if (!desk || badged === n) return;
  badged = n;
  const k = h('canvas', { width: 32, height: 32 }), x = k.getContext('2d');
  x.fillStyle = '#C93A2B';
  x.beginPath();
  x.arc(16, 16, 16, 0, 7);
  x.fill();
  x.fillStyle = '#fff';
  x.font = `600 ${n > 9 ? 17 : 22}px Geist, sans-serif`;
  x.textAlign = 'center';
  x.textBaseline = 'middle';
  x.fillText(n > 99 ? '99' : String(n), 16, 17);
  desk.badge(n, k.toDataURL());
}
const told = new Set(); // chats with an alert that is still there
/** A message came while BAATLY was not in front. */
async function tellMe(c, m) {
  if (!m || c.archived || muted(c) || c.hide) return;
  const body = `${c.gid ? `${core.nameOf(m.f, c)}: ` : ''}${short(m, c)}`;
  told.add(c.id);
  if (!desk) return calls.alertMessage(c, c.name, body);
  const url = core.face(c.gid ?? c.peer ?? c.id, c.pv, !!c.gid);
  let pic = null;
  if (url) {
    try {
      const i = new Image(), k = h('canvas', { width: 92, height: 92 });
      i.src = url;
      await i.decode();
      const s = Math.min(i.naturalWidth, i.naturalHeight);
      k.getContext('2d').drawImage(i, (i.naturalWidth - s) / 2, (i.naturalHeight - s) / 2, s, s, 0, 0, 92, 92);
      pic = k.toDataURL('image/jpeg', 0.85);
    } catch {}
  }
  if (c.unread) desk.alert({ id: m.id, chat: c.id, title: c.name, body, initials: c.initials, color: c.color, pic, reply: !core.canWrite(c) });
}
const muted = (c) => c.mute && (c.mute === true || c.mute === -1 || c.mute > core.now());

function build() {
  rows.clear();
  const list = h('div.list', {}), off = h('div.off', { hidden: true }, 'Connecting…');
  tab = 'chats';
  const search = h('input', { type: 'search', placeholder: 'Search', 'aria-label': 'Search chats', oninput: (e) => ((find = e.target.value.trim().toLowerCase()), render()) });
  const p = h('section.pane', { 'aria-label': 'Chat' });
  const tip = h('div.tip', { hidden: true }, icon('call', 22), h('div', {}, h('b', {}, 'Get calls and messages here'), h('small', {}, 'An alert when BAATLY is behind other windows'), h('p', {}, h('button.btn', { onclick: alertsOn }, 'Turn on'), h('button.link', { onclick: () => (calls.notNow(), render()) }, 'Not now'))));
  const count = h('i.dot', { hidden: true }), fil = h('div.fil', { role: 'group', 'aria-label': 'Filter' }), mine = h('aside.side', { hidden: true });
  const go = (k, i, t, x) => h('button', { 'data-tab': k, title: t, onclick: () => setTab(k) }, icon(i, 25), h('span', {}, t), x);
  const rail = h('nav.rail', { 'aria-label': 'BAATLY' }, go('chats', 'forum', 'Chats', count), go('calls', 'call', 'Calls'), go('status', 'motion_photos_on', 'Status', h('i.dot.s', { hidden: true })), go('channels', 'campaign', 'Channels', h('i.dot.s', { hidden: true })), go('community', 'groups', 'Community'), h('i.gap'), go('media', 'photo_library', 'Media'), go('settings', 'settings', 'Settings'));
  const root = h('div.main', {}, rail,
    h('aside.side.list1', {},
      h('header', {}, h('h1', {}, 'Chats'), h('div', {},
        h('button.icon', { 'aria-label': 'New chat', title: 'New chat', onclick: newChat }, icon('edit', 23)),
        h('button.icon', { 'aria-label': 'Menu', title: 'Menu', onclick: (e) => menu(e.currentTarget, [calls.alerts() === 'on' ? [calls.hidesNames() ? 'visibility' : 'visibility_off', calls.hidesNames() ? 'Show names in alerts' : 'Hide names in alerts', () => (calls.hideNames(!calls.hidesNames()), toast(calls.hidesNames() ? 'Alerts say only BAATLY now' : 'Alerts show names and messages'))] : desk ? ['computer', 'This computer', thisComputer] : calls.alerts() === 'none' ? null : ['notifications', 'Turn on alerts', alertsOn], ['lock', 'Privacy Policy', () => open(`${API_SITE}/privacy`, '_blank', 'noopener')], ['logout', 'Log out', logOut]]) }, icon('more_vert', 24)))),
      h('label.find', {}, icon('search', 21), search), off, tip, fil, list), mine, p);
  ui = { root, list, off, tip, count, fil, mine, rail, search, pane: p, chat: undefined };
  app.replaceChildren(root);
  setTab('chats');
  updates.begin();
}
// ------------------------------------------------------------------ the bar on the left
const BESIDE = ['media', 'settings', 'status', 'channels']; // these have a page of their own instead of a chat
let tab = 'chats', only = 'all', callFind = '', deep = false;
/** 'chats', 'calls', 'media' or 'settings'. The open chat stays as it is behind the last two. */
function setTab(t) {
  if (!ui) return;
  tab = t;
  deep = false;
  menuNow?.();
  ui.wide?.remove();
  ui.wide = ui.calls = null;
  updates.close();
  if (BESIDE.includes(t)) more.closeInfo();
  for (const b of ui.rail.querySelectorAll('button')) b.setAttribute('aria-current', String(b.dataset.tab === t));
  ui.root.dataset.tab = t;
  ui.root.querySelector('.list1').hidden = t !== 'chats';
  ui.mine.hidden = t === 'chats' || t === 'media';
  ui.pane.hidden = BESIDE.includes(t);
  if (['status', 'channels', 'community'].includes(t)) {
    for (const k of Object.keys(ui.mine.dataset)) delete ui.mine.dataset[k];
    updates.open(t, { side: ui.mine, page: (e, open) => ((deep = !!open), ui.wide?.remove(), ui.root.append((ui.wide = e)), render()) });
  }
  if (t === 'media') ui.root.append((ui.wide = more.mediaPage()));
  if (t === 'settings') {
    const show = (first) => {
      deep = !first;
      ui.mine.replaceChildren(h('header', {}, h('h1', {}, 'Settings')), h('div.list', {}, more.settingsList(() => show())));
      ui.wide?.remove();
      ui.root.append((ui.wide = more.settingsPage()));
      render();
    };
    show(true);
  }
  if (t === 'calls') {
    const list = h('div.list', {});
    ui.mine.replaceChildren(h('header', {}, h('h1', {}, 'Calls'), h('div', {}, h('button.icon', { 'aria-label': 'New call link', title: 'New call link', onclick: more.newLink }, icon('link', 23)), h('button.icon', { 'aria-label': 'New call', title: 'New call', onclick: more.newCall }, icon('call', 22)))),
      h('label.find', {}, icon('search', 21), h('input', { type: 'search', placeholder: 'Search', 'aria-label': 'Search calls', value: callFind, oninput: (e) => ((callFind = e.target.value.trim().toLowerCase()), (ui.calls.sig = null), render()) })), list);
    ui.calls = { list, sig: null };
  }
  render();
}
function other() {
  ui.root.classList.toggle('chat', tab === 'media' ? false : BESIDE.includes(tab) ? deep : !!st.open);
  const f = updates.fresh();
  for (const k of ['status', 'channels']) ui.rail.querySelector(`button[data-tab=${k}] .dot`).hidden = !f[k];
  updates.drawPlaces();
  if (!ui.calls) return;
  const l = more.allCalls(), sig = JSON.stringify([callFind, l.length, l[0]?.m.id, [...st.chats.values()].filter((c) => c.fav).map((c) => [c.id, c.name, c.pv])]);
  if (ui.calls.sig !== sig) (ui.calls.sig = sig), ui.calls.list.replaceChildren(...more.callsList(callFind));
}
/** To this message, in its chat. */
function goTo(c, m) {
  if (BESIDE.includes(tab)) setTab('chats');
  if (st.open !== c.id) openChat(c.id);
  const i = c.msgs.indexOf(m);
  shown = Math.max(shown, c.msgs.length - i + 20);
  atEnd = false;
  render();
  setTimeout(() => {
    const e = bubbles.get(m.id)?.e;
    if (!e?.isConnected) return;
    e.scrollIntoView({ block: 'center' });
    e.classList.add('lit');
    setTimeout(() => e.classList.remove('lit'), 1600);
  }, 90);
}
/** The open chat is drawn anew, where it was. */
function again() {
  if (ui) (ui.kind = null), render();
}
async function alertsOn() {
  if (calls.alerts() === 'off') return void dialog(h('h2', {}, 'Alerts are blocked'), h('p', {}, 'Click the icon at the left of the address bar, set Notifications to Allow, then reload this page.'));
  toast((await calls.allowAlerts()) ? 'Alerts are on' : 'Alerts are off');
  render();
}
/** Settings of the desktop app on this computer. */
async function thisComputer() {
  let s = await desk.settings();
  const list = h('div', {});
  const row = (k, t, sub, on) => h('label.set', {}, h('span', {}, h('b', {}, t), h('small', {}, sub)), h('input', { type: 'checkbox', role: 'switch', checked: on, onchange: async (e) => {
    if (k === 'lock' && e.target.checked) {
      e.target.checked = false;
      const pin = await newPin();
      if (pin) (s = await desk.set('lock', pin)), toast('BAATLY locks after 5 minutes away');
    } else s = await desk.set(k, e.target.checked);
    draw();
  } }));
  const draw = () => list.replaceChildren(
    row('startup', 'Start with Windows', 'BAATLY is ready when you log in', s.startup),
    row('keep', 'Keep running when closed', 'Messages and calls still reach you', s.keep),
    row('hideNames', 'Hide names in alerts', 'Good for a shared office', s.hideNames),
    row('lock', 'Lock when you step away', 'Asks for a PIN after 5 minutes', s.lock));
  draw();
  const d = dialog(h('h2', {}, 'This computer'), list, h('p.ver', {}, `BAATLY for Windows ${s.version}. New versions install by themselves.`), h('div.do', {}, h('button.btn', { onclick: () => d.close() }, 'Done')));
}
function newPin() {
  return new Promise((ok) => {
    let pin = null;
    const a = h('input.pin', { type: 'password', inputmode: 'numeric', maxlength: 8, placeholder: 'New PIN', 'aria-label': 'New PIN' }), b = h('input.pin', { type: 'password', inputmode: 'numeric', maxlength: 8, placeholder: 'Once more', 'aria-label': 'New PIN once more' }), bad = h('p.bad', { role: 'alert' });
    const d = dialog(h('h2', {}, 'PIN for this computer'), h('p', {}, '4 to 8 digits. Forgot it later? Then you log out here and link this computer again.'), h('form', { onsubmit: (e) => {
      e.preventDefault();
      if (!/^\d{4,8}$/.test(a.value)) return (bad.textContent = 'Use 4 to 8 digits.'), a.focus();
      if (a.value !== b.value) return (bad.textContent = 'The two are not the same.'), b.focus();
      pin = a.value;
      d.close();
    } }, a, b, bad, h('div.do', {}, h('button.btn.soft', { type: 'button', onclick: () => d.close() }, 'Cancel'), h('button.btn', {}, 'Set PIN'))));
    d.addEventListener('close', () => ok(pin));
  });
}
async function logOut() {
  if (await ask('Log out of this computer?', 'Your chats are removed from this browser. They stay on your phone.', 'Log out')) core.out('me');
}

function side() {
  ui.off.hidden = st.online;
  ui.tip.hidden = calls.alerts() !== 'ask';
  const at = (c) => c.msgs.at(-1)?.at ?? 0;
  let l = [...st.chats.values()].filter((c) => !c.hide);
  const old = l.filter((c) => c.archived);
  const names = [...new Set(l.flatMap((c) => c.ls ?? []))].sort((a, b) => a.localeCompare(b)), un = l.filter((c) => c.unread > 0 && !c.archived).length;
  const FIL = [['all', 'All'], ['unread', un ? `Unread ${un}` : 'Unread'], ['groups', 'Groups'], ['fav', 'Favourites'], ...names.map((n) => ['ls:' + n, n])];
  if (!FIL.some((x) => x[0] === only)) only = 'all';
  const fs = JSON.stringify([FIL, only]);
  if (ui.fil.sig !== fs) (ui.fil.sig = fs), ui.fil.replaceChildren(...FIL.map(([k, t]) => h('button' + (k === only ? '.on' : ''), { 'aria-pressed': String(k === only), onclick: () => ((only = k), (archived = false), render()) }, t)));
  if (find) l = l.filter((c) => c.name?.toLowerCase().includes(find) || c.msgs.some((m) => !m.dl && m.k !== 4 && m.t.toLowerCase().includes(find)));
  else if (only !== 'all') l = l.filter((c) => !c.archived && (only === 'unread' ? c.unread > 0 || c.id === st.open : only === 'groups' ? c.gid : only === 'fav' ? c.fav : c.ls?.includes(only.slice(3))));
  else l = l.filter((c) => !!c.archived === archived);
  l.sort((a, b) => (find ? 0 : (b.pinned ? 1 : 0) - (a.pinned ? 1 : 0)) || at(b) - at(a) || (a.name ?? '').localeCompare(b.name ?? ''));
  const out = l.map((c) => {
    const hit = find && !c.name?.toLowerCase().includes(find) ? c.msgs.findLast((m) => !m.dl && m.k !== 4 && m.t.toLowerCase().includes(find)) : null;
    const m = hit ?? c.msgs.at(-1), on = calls.inCall(c.peer ?? c.gid), ty = on ? `${calls.callName()}, ${on.toLowerCase()}` : !hit && typingText(c), un = c.unread > 0 && st.open !== c.id;
    const sig = JSON.stringify([c.name, c.pinned, muted(c), un && c.unread, st.open === c.id, ty, m?.id, m && short(m, c), m && core.tickOf(m), m?.err, m && shortDay(m.at), core.face(c.gid ?? c.peer ?? c.id, c.pv, !!c.gid), core.closed(c)]);
    const have = rows.get(c.id);
    if (have?.sig === sig) return have.e;
    const words = core.closed(c) ? 'Only on your phone' : m ? `${c.gid && !m.me && m.f && m.k !== 4 ? core.nameOf(m.f, c) + ': ' : ''}${short(m, c)}` : '';
    const e = h('button.row' + (st.open === c.id ? '.on' : '') + (un ? '.new' : ''), { onclick: () => openChat(c.id), oncontextmenu: (ev) => (ev.preventDefault(), more.rowMenu(ev.currentTarget, c)), 'aria-current': st.open === c.id ? 'true' : null }, avatar(c),
      h('div', {}, h('p', {}, h('b', {}, c.name || 'Unknown'), m && !core.closed(c) && h('time', {}, shortDay(m.at))),
        h('p.last', {}, ty ? h('span.on-text', {}, ty) : [m?.me && m.k !== 4 && !core.closed(c) && tick(m, 18), h('span', {}, words)], muted(c) && icon('volume_off', 17), c.pinned && icon('push_pin', 16), un && h('i.badge', { 'aria-label': `${c.unread} unread` }, c.unread > 99 ? '99+' : String(c.unread)))));
    e.querySelectorAll('.badge').forEach((b) => (b.style.fontStyle = 'normal'));
    rows.set(c.id, { sig, e });
    return e;
  });
  if (!find && only === 'all' && (archived || old.length)) {
    const n = old.filter((c) => c.unread > 0).length;
    out.unshift(h('button.row', { onclick: () => ((archived = !archived), render()) }, icon(archived ? 'arrow_back' : 'archive', 22), h('div', {}, h('b', {}, archived ? 'All chats' : 'Archived')), !archived && n > 0 && h('span.badge', {}, String(n))));
  }
  if (!out.length) out.push(h('p.none', {}, find ? 'Nothing found' : only !== 'all' ? { unread: 'All read', groups: 'No groups yet', fav: 'No favourites yet. Right-click a chat to add it.' }[only] ?? 'Nothing here' : 'No chats yet. Start one with the pencil above.'));
  place(ui.list, out);
}
/** Puts `want` into `box` and touches only what changed, so focus and scrolling stay. */
function place(box, want) {
  const keep = new Set(want);
  for (const e of [...box.children]) keep.has(e) || e.remove();
  want.forEach((e, i) => box.children[i] === e || box.insertBefore(e, box.children[i] ?? null));
}

function newChat() {
  const list = h('div.list', {});
  const ids = Object.entries(st.people).filter(([id]) => id !== st.me.id && !blockedOrHidden(id)).sort((a, b) => a[1].localeCompare(b[1]));
  const draw = (q) => {
    const l = ids.filter(([, n]) => n.toLowerCase().includes(q)).slice(0, 200);
    list.replaceChildren(...(l.length ? l.map(([id, n]) => h('button.row', { onclick: async () => {
      try {
        const c = await core.chatWith(id);
        d.close();
        c.hide ? toast('This chat is only on your phone') : openChat(c.id);
      } catch (e) {
        toast(why(e));
      }
    } }, avatar([...st.chats.values()].find((c) => c.peer === id) ?? { id, color: [...id].reduce((a, x) => a + x.charCodeAt(0), 0) % 7, initials: n.slice(0, 1).toUpperCase() }), h('div', {}, h('b', {}, n)))) : [h('p.none', {}, 'Nobody found. Try their number or @username with the button above.')]));
  };
  const d = dialog(h('h2', {}, 'New chat'), h('label.find', {}, icon('search', 21), h('input', { type: 'search', placeholder: 'Search name', 'aria-label': 'Search name', oninput: (e) => draw(e.target.value.trim().toLowerCase()) })), h('div.first', {}, [['group_add', 'New group', more.newGroup], ['person_add', 'New contact', more.newContact], ['alternate_email', 'By number or @username', more.newPerson]].map(([i, t, f]) => h('button.row', { onclick: () => (d.close(), f()) }, h('span.ci', {}, icon(i, 23)), h('div', {}, h('b', {}, t)))), h('button.row', { onclick: async () => {
    const c = await core.chatWith(st.me.id);
    d.close();
    openChat(c.id);
  } }, avatar(core.chatOf(st.me.id) ?? { id: st.me.id, color: 2, initials: (st.me.name || 'Y').slice(0, 1).toUpperCase() }), h('div', {}, h('b', {}, `${st.me.name || 'You'}${st.me.name ? ' (You)' : ''}`), h('p.last', {}, h('span', {}, 'Message yourself'))))), list);
  draw('');
}
const blockedOrHidden = (id) => {
  const c = [...st.chats.values()].find((c) => c.peer === id);
  return c && (c.hide || c.blk);
};

function openChat(id) {
  if (BESIDE.includes(tab)) setTab('chats');
  if (st.open === id) return;
  saveDraft();
  more.endPick();
  reply = null;
  shown = 60;
  atEnd = true;
  core.openChat(id);
}
function saveDraft() {
  if (ui?.text && ui.chat) {
    drafts.set(ui.chat, ui.text.value);
    const c = st.chats.get(ui.chat);
    if (c && ui.text.value) core.typingIn(c, false);
  }
}

// ------------------------------------------------------------------ one chat
function pane() {
  const c = st.chats.get(st.open);
  const kind = c ? `${c.id}|${core.closed(c)}|${core.canWrite(c)}` : '';
  let from = null;
  if (ui.kind !== kind) {
    if (ui.chat === c?.id) saveDraft(), !atEnd && ui.box?.isConnected && (from = ui.box.scrollHeight - ui.box.scrollTop);
    ui.kind = kind;
    ui.chat = c?.id;
    c ? frameChat(c) : idle();
  }
  more.follow(c);
  if (!c) return;
  more.paint(ui.pane, c);
  const sub = core.isMe(c) ? 'Message yourself' : typingText(c) || (c.blk ? '' : c.gid ? (c.mem ?? []).filter((x) => x !== st.me.id).map((x) => core.nameOf(x, c)).slice(0, 12).join(', ') : c.presence || '');
  if (ui.sub.textContent !== sub) ui.sub.textContent = sub;
  ui.sub.className = sub.endsWith('typing…') || sub === 'online' ? 'on-text' : '';
  if (ui.name.textContent !== c.name) ui.name.textContent = c.name;
  const face = core.face(c.gid ?? c.peer, c.pv, !!c.gid);
  if (ui.face !== face) (ui.face = face), ui.av.replaceWith((ui.av = avatar(c, '.s')));
  if (!core.closed(c)) messages(c), from !== null && ((ui.box.scrollTop = ui.box.scrollHeight - from), (atEnd = false));
}
function idle() {
  ui.text = ui.box = null;
  ui.pane.replaceChildren(h('div.idle', {}, h('img', { src: '/img/baatu.webp', height: 130, alt: '' }), h('h2', {}, 'BAATLY on your computer'), h('p', {}, 'Pick a chat, or start here. What you do is on your phone too.'),
    h('div.quick', {}, [['edit', 'New chat', newChat], ['person_add', 'Find someone', more.newPerson], ['mail', 'Invite a friend', more.invite], ['call', 'New call', more.newCall]].map(([i, t, f]) => h('button', { onclick: f }, h('span.ci', {}, icon(i, 24)), t)))));
}
function frameChat(c) {
  bubbles.clear();
  ui.name = h('b', {}, c.name);
  ui.sub = h('small');
  ui.av = avatar(c, '.s');
  ui.face = core.face(c.gid ?? c.peer, c.pv, !!c.gid);
  ui.text = null;
  const ring = (video, i, t) => h('button.icon', { 'aria-label': t, title: t, onclick: () => (c.gid ? calls.startGroup(c, video) : calls.start(c, video)) }, icon(i, 24));
  const head = h('header', {}, h('button.icon.back', { 'aria-label': 'Back', onclick: () => openChat(null) }, icon('arrow_back')), h('button.hd', { title: c.peer ? 'Contact info' : 'Group info', onclick: () => more.openInfo(c) }, ui.av, h('div', {}, ui.name, ui.sub)), c.peer && c.peer !== st.me.id && !c.blk && [ring(true, 'videocam', 'Video call'), ring(false, 'call', 'Voice call')], c.gid && !c.left && !core.closed(c) && [ring(true, 'videocam', 'Group video call'), ring(false, 'call', 'Group voice call')],
    !core.closed(c) && h('button.icon', { 'aria-label': 'Search in this chat', title: 'Search', onclick: () => more.openSearch(c) }, icon('search', 24)), h('button.icon', { 'aria-label': 'Chat options', title: 'Options', onclick: (e) => more.chatMenu(e.currentTarget, c) }, icon('more_vert', 24)));
  if (core.closed(c)) {
    ui.pane.replaceChildren(head, h('div.idle', {}, icon('smartphone', 46), h('h2', {}, 'Only on your phone'), h('p', {}, 'Sharing is stopped in this chat, so its messages stay on your phone.')));
    return;
  }
  const no = core.canWrite(c);
  ui.box = h('div.msgs', {
    onscroll: () => {
      const b = ui.box;
      atEnd = b.scrollHeight - b.scrollTop - b.clientHeight < 80;
      ui.down.hidden = atEnd;
      if (b.scrollTop < 300 && c.msgs.length > shown) {
        const from = b.scrollHeight - b.scrollTop;
        shown += 80;
        messages(c);
        b.scrollTop = b.scrollHeight - from;
      }
    },
  });
  const seen = ui.box;
  new ResizeObserver(() => atEnd && (seen.scrollTop = seen.scrollHeight)).observe(seen); // a panel opened, or the window changed
  ui.down = h('button.down', { hidden: true, 'aria-label': 'Go to the newest message', onclick: () => ((atEnd = true), (ui.box.scrollTop = ui.box.scrollHeight)) }, icon('keyboard_arrow_down', 28));
  const pick = more.picking(c);
  ui.write = h('div.write', {}, pick ? more.pickBar() : no ? h('p.no', {}, no) : null);
  ui.pane.replaceChildren(head, ui.box, ui.down, ui.write);
  if (!no && !pick) composer(c);
}

function composer(c) {
  const text = (ui.text = h('textarea', {
    rows: 1, placeholder: 'Message', 'aria-label': `Message to ${c.name}`, value: drafts.get(c.id) ?? '',
    oninput: () => (fit(), core.typingIn(c, !!text.value.trim())),
    onkeydown: (e) => {
      if (e.key === 'Enter' && !e.shiftKey && !e.isComposing) e.preventDefault(), go();
      if (e.key === 'Escape' && reply) (reply = null), over();
    },
    onpaste: (e) => {
      const f = [...(e.clipboardData?.files ?? [])];
      if (f.length) e.preventDefault(), offer(c, f);
    },
  }));
  const pick = h('input', { type: 'file', multiple: true, hidden: true, onchange: () => (offer(c, [...pick.files]), (pick.value = '')) });
  const panel = h('div.under', { hidden: true }), faces = h('button.icon', { 'aria-label': 'Emoji and stickers', title: 'Emoji and stickers', onclick: () => ((panel.hidden = !panel.hidden), faces.replaceChildren(icon(panel.hidden ? 'mood' : 'keyboard', 25)), !panel.hidden && !panel.firstChild && pickers(panel, c, text)) }, icon('mood', 25));
  const quote = h('div'), send = h('button.round.go', { onclick: () => (text.value.trim() ? go() : record(c, line, text)) });
  const line = h('div.line', {}, h('button.round', { 'aria-label': 'Send a file or photo', title: 'Send a file or photo', onclick: () => pick.click() }, icon('add', 27)), h('div.box', {}, text, faces), send, pick);
  const fit = () => {
    text.style.height = '47px';
    text.style.height = `${Math.min(160, text.scrollHeight)}px`;
    const w = !!text.value.trim();
    if (send.dataset.w !== String(w)) (send.dataset.w = w), send.replaceChildren(icon(w ? 'arrow_upward' : 'mic', 26)), send.setAttribute('aria-label', w ? 'Send' : 'Record a voice message');
  };
  const over = (ui.over = () =>
    quote.replaceChildren(...(reply ? [h('div.over', {}, h('div', {}, h('b', {}, reply.me ? 'You' : core.nameOf(reply.f ?? c.peer, c)), h('span', {}, short(reply, c))), h('button.icon', { 'aria-label': 'No reply', onclick: () => ((reply = null), over()) }, icon('close', 21)))] : [])));
  const go = () => {
    const t = text.value.trim();
    if (!t) return;
    if (new TextEncoder().encode(t).length > 40_000) return toast('This message is too long.');
    core.send(c, reply ? `↪ ${short(reply, c).split('\n')[0]}\n${t}` : t);
    text.value = '';
    reply = null;
    atEnd = true;
    over();
    fit();
    text.focus();
  };
  ui.write.replaceChildren(quote, line, panel);
  over();
  fit();
  text.focus();
}

function messages(c) {
  const box = ui.box, l = c.msgs.slice(-shown), out = [];
  if (c.msgs.length <= shown) {
    const { n, of } = st.sync;
    out.push(n < of ? older(n, of) : bubbles.get('top')?.e ?? remember('top', h('p.older', {}, icon('lock', 16), 'End-to-end encrypted. Older messages may be on your phone.')));
  }
  let day = 0, last = null;
  for (const m of l) {
    const d = dayStart(m.at);
    if (d !== day) {
      const t = dayName(m.at), k = `day${d}${t}`;
      out.push(bubbles.get(k)?.e ?? remember(k, h('p.day', {}, t)));
      day = d;
      last = null;
    }
    const who = m.k === 4 ? 'sys' : m.me ? 'me' : m.f ?? c.peer, first = who !== last;
    last = who;
    const url = core.ready(m);
    const sig = JSON.stringify([m.t, core.tickOf(m), m.s > 0, m.md && { ...m.md, thumb: 0 }, m.r, m.rx, m.dl, m.err, m.p === undefined ? null : Math.round(m.p * 100), m.shown, m.st, more.picking(c) && more.picking(c).ids.has(m.id), first, !!url, c.gid && !m.me && core.nameOf(who, c)]);
    const have = bubbles.get(m.id);
    out.push(have?.sig === sig ? have.e : remember(m.id, bubble(c, m, first), sig));
  }
  const on = calls.inCall(c.peer ?? c.gid);
  if (on) {
    const k = `call${calls.current().id}${on}`;
    out.push(bubbles.get(k)?.e ?? remember(k, h('div.m.gap', {}, h('button.b.now', { onclick: calls.show }, h('span', {}, icon('call', 22)), h('span', {}, h('b', {}, calls.callName()), h('small', {}, `${on}. Click to return`))))));
  }
  const from = box.scrollHeight - box.scrollTop, stick = atEnd;
  place(box, out);
  if (stick) box.scrollTop = box.scrollHeight;
  else if (box.scrollTop < 5) box.scrollTop = box.scrollHeight - from;
}
const remember = (k, e, sig = '') => (bubbles.set(k, { sig, e }), e);
function older(n, of) {
  const have = bubbles.get('older');
  if (have) return have.e;
  return remember('older', h('button.older', { onclick: progress }, icon('sync', 20, 'spin'), 'Syncing older messages. Click to see progress.'));
}
function progress() {
  const bar = h('i'), pc = h('b');
  const d = dialog(h('h2', {}, 'Syncing older messages'), h('div.bar', {}, bar), pc, h('p', {}, 'Keep BAATLY open on your phone while syncing older messages. To see your full chat history, check your phone.'), h('div.do', {}, h('button.btn', { onclick: () => d.close() }, 'OK')));
  const draw = () => {
    if (!d.isConnected) return clearInterval(t);
    const p = Math.round((100 * st.sync.n) / Math.max(1, st.sync.of));
    bar.style.width = pc.textContent = `${p}%`;
    if (p >= 100) d.close();
  };
  const t = setInterval(draw, 500);
  draw();
}

const URLS = /\bhttps?:\/\/[^\s<>"']+[^\s<>"'.,;:!?)\]]/gi;
function words(t) {
  const e = h('div.txt', {});
  let i = 0;
  for (const m of t.matchAll(URLS)) {
    e.append(t.slice(i, m.index), h('a', { href: m[0], target: '_blank', rel: 'noopener noreferrer' }, m[0]));
    i = m.index + m[0].length;
  }
  e.append(t.slice(i));
  if (/^(?:\p{Extended_Pictographic}[\u{1F3FB}-\u{1F3FF}\uFE0F\u200D]*){1,3}$/u.test(t.trim())) e.classList.add('big');
  return e;
}

function bubble(c, m, first) {
  if (m.k === 4) return h('p.sys', {}, m.t);
  const md = m.md ?? {}, inside = [];
  if (c.gid && !m.me && first) inside.push(h('div.who', {}, core.nameOf(m.f, c)));
  let text = m.t;
  if (m.dl) inside.push(h('div.gone', {}, 'This message was deleted'));
  else if (m.bad) inside.push(h('div.gone', {}, m.t));
  else {
    const tp = m.tpc && c.tps?.find((t) => t.i === m.tpc);
    if (tp) inside.push(h('div.tp', {}, `In "${tp.n}"`));
    if (md.fw) inside.push(h('div.tp', {}, 'Forwarded'));
    if (md.sr) inside.push(h('div.q.st', {}, picture(md.sr.th), h('div', {}, h('b', {}, m.me ? `Status of ${md.sr.n ?? ''}` : 'Your status'), String(md.sr.t ?? ''))));
    if (md.mention) inside.push(h('div.q.st', {}, picture(md.mention.th), h('div', {}, h('b', {}, m.me ? 'You mentioned them in your status' : 'Mentioned you in their status'), String(md.mention.t ?? ''))));
    if (md.gq) inside.push(h('div.q', {}, h('b', {}, `${md.gq.n ?? ''} in ${md.gq.g ?? 'a group'}`), String(md.gq.t ?? '')));
    if (text.startsWith('↪ ')) {
      const i = text.indexOf('\n');
      inside.push(h('div.q', {}, text.slice(2, i < 0 ? undefined : i)));
      text = i < 0 ? '' : text.slice(i + 1);
    }
    const hidden = md.sp && !m.me && !m.shown;
    const x = hidden && !m.k ? h('button.phone', { onclick: () => ((m.shown = true), render()) }, icon('visibility', 22), 'Hidden message. Click to see it.') : part(c, m, md, hidden);
    if (x) inside.push(x);
    if (hidden) text = '';
    if (text.trim() && m.k !== 10) inside.push(words(text));
  }
  // A double click answers too, unless it was to pick a word.
  const e = h('div.m', { ondblclick: (ev) => !m.dl && !m.bad && !core.canWrite(c) && (m.s || !m.me) && !ev.target.closest('button,a,input') && !String(getSelection()).trim() && answer(m) },
    h('div.b', {}, inside, h('footer', {}, m.st && !m.dl && icon('star', 14), m.x && !m.dl && icon('timer', 14), md.ed && !m.dl && h('span', {}, 'Edited'), h('span', {}, clock(m.at)), tick(m)), rxs(m)),
    !m.dl && !m.bad && acts(c, m));
  const pick = more.picking(c);
  if (pick) {
    const on = pick.ids.has(m.id);
    e.classList.add('pick');
    e.setAttribute('role', 'checkbox');
    e.setAttribute('aria-checked', String(on));
    e.tabIndex = 0;
    e.prepend(icon(on ? 'check_box' : 'check_box_outline_blank', 24, on ? 'ck yes' : 'ck'));
    e.addEventListener('click', (ev) => (ev.preventDefault(), ev.stopPropagation(), more.toggle(m)), true);
    e.addEventListener('keydown', (ev) => ev.key === ' ' && (ev.preventDefault(), more.toggle(m)));
  }
  e.classList.toggle('me', !!m.me);
  e.classList.toggle('gap', first);
  e.classList.toggle('rx', !!(m.r || Object.keys(m.rx ?? {}).length));
  if (!m.err) return e;
  return h('div', {}, e, h('button.err', { onclick: (ev) => menu(ev.currentTarget, [(!core.api || m.md?.id || !m.k || m.file) && ['refresh', 'Try again', () => core.tryAgain(c, m)], ['delete', 'Delete', () => core.giveUp(c, m)]]) }, `${m.err} Click for options.`));
}
/** A small copy that came inside a message. */
const picture = (b) => (typeof b === 'string' && b.length < 60_000 && /^[A-Za-z0-9+/=]+$/.test(b) ? h('img', { src: `data:image/${b.startsWith('UklG') ? 'webp' : b.startsWith('/9j') ? 'jpeg' : 'png'};base64,${b}`, alt: '' }) : null);
function rxs(m) {
  if (m.dl) return null;
  const all = [...Object.values(m.rx ?? {}), ...(m.r ? [m.r] : [])];
  if (!all.length) return null;
  return h('span.rxs', { 'aria-label': 'Reactions' }, [...new Set(all)].slice(0, 4).join(''), all.length > 1 && ` ${all.length}`);
}
const onPhone = (i, t) => h('div.phone', {}, icon(i, 24), h('span', {}, t));
const load = (m) => core.fetchFile(m).catch((e) => (toast(why(e)), null));

/** What isn't text. */
function part(c, m, md, hidden) {
  if (md.once) return onPhone('timer', `View once ${{ image: 'photo', video: 'video', voice: 'voice message' }[md.type] ?? 'message'}. Open it on your phone.`);
  const busy = m.p !== undefined, pc = busy && `${Math.round(m.p * 100)}%`;
  const url = core.ready(m);
  if (m.k === 2 && md.stk) {
    if (!url && !busy) load(m);
    return h('img.stk', { src: url ?? thumb(md) ?? '', alt: 'Sticker' });
  }
  if (m.k === 2 || m.k === 9) {
    const film = m.k === 9;
    if (!film && !url && !busy && !hidden && (m.file || (md.size ?? 0) < 8e6) && !m.noFile) core.fetchFile(m).catch((e) => ((m.noFile = why(e)), (bubbles.delete(m.id), render())));
    const pic = !film && url ? url : m.file && !film ? url : null;
    const e = h('button.pic' + (hidden ? '.sp' : ''), {
      'aria-label': hidden ? 'Hidden. Click to see it.' : film ? 'Play video' : 'Open photo',
      onclick: async () => {
        if (hidden) return (m.shown = true), render();
        if (busy) return;
        const u = await load(m);
        if (u) view(c, m, u);
      },
    }, pic ? h('img', { src: pic, alt: 'Photo' }) : thumb(md) && h('img.th', { src: thumb(md), alt: '' }),
      busy ? h('span.on', {}, pc) : hidden ? h('span.on', {}, icon('visibility', 22), 'Click to see') : film ? h('span.on', {}, icon('play_arrow', 27), md.dur ? secs(md.dur) : size(md.size ?? 0)) : !pic && h('span.on', {}, m.noFile ? 'On your phone' : icon('download', 24)));
    const r = Math.max(0.6, Math.min(1.8, (md.w || 4) / (md.h || 3)));
    e.style.aspectRatio = String(r);
    return e;
  }
  if (m.k === 1) return voice(m, md, pc);
  if (m.k === 3) {
    const n = md.name ?? 'File', ext = n.split('.').pop().toLowerCase();
    return h('button.file', { onclick: () => !busy && save(m), 'aria-label': `Download ${n}` }, h('span', {}, icon(ext === 'pdf' ? 'picture_as_pdf' : ['zip', 'rar', '7z'].includes(ext) ? 'folder_zip' : 'insert_drive_file', 25)),
      h('span', {}, h('b', {}, n), h('small', {}, busy ? `${size((md.size ?? m.file?.size ?? 0) * m.p)} of ${size(md.size ?? m.file?.size ?? 0)}` : `${size(md.size ?? m.file?.size ?? 0)}${m.me ? '' : ', click to save'}`)));
  }
  if (m.k === 5) {
    const votes = Object.values(md.votes ?? {}), n = (i) => votes.filter((v) => v.includes(i)).length;
    return h('div.poll', {}, h('b', {}, md.q ?? 'Poll'), (md.opts ?? []).map((o, i) => {
      const bar = h('i');
      bar.style.width = `${votes.length ? (100 * n(i)) / votes.length : 0}%`;
      return h('div', {}, h('p', {}, String(o?.t ?? o), h('span', {}, String(n(i)))), h('div.t', {}, bar));
    }), h('small', {}, 'Vote on your phone'));
  }
  if (m.k === 6 && typeof md.lat === 'number') return h('div', {}, onPhone('location_on', md.live ? 'Live location. See it move on your phone.' : 'Location'), h('a', { href: `https://www.google.com/maps/search/?api=1&query=${md.lat},${md.lng}`, target: '_blank', rel: 'noopener noreferrer' }, 'Open in Google Maps'));
  if (m.k === 7) return h('div', {}, onPhone('person', md.name ?? 'Contact'), (md.phones ?? (md.phone ? [md.phone] : [])).map((p) => h('div', {}, String(p?.n ?? p))));
  if (m.k === 10) return h('div.phone', {}, icon(md.missed && !m.me ? 'call_missed' : md.v ? 'videocam' : 'call', 22), h('span', {}, callWords(m)));
  if (m.k) return onPhone({ 8: 'event', 11: 'checklist', 12: 'account_balance_wallet', 13: 'inventory_2', 14: 'screen_share' }[m.k] ?? 'smartphone', `${short(m, c)}. Open it on your phone.`);
  return null;
}
const thumb = (md) => (typeof md.thumb === 'string' && /^[A-Za-z0-9+/=]+$/.test(md.thumb) ? `data:image/png;base64,${md.thumb}` : null);

let sound = null; // { id, a }
function voice(m, md, pc) {
  const btn = h('button', { 'aria-label': 'Play' }), bar = h('input', { type: 'range', min: 0, max: 1000, value: 0, 'aria-label': 'Position' }), t = h('small', {}, pc || secs(m.vs ?? 0));
  const set = (on) => (btn.replaceChildren(icon(on ? 'pause' : 'play_arrow', 27)), btn.setAttribute('aria-label', on ? 'Pause' : 'Play'));
  set(false);
  const tie = (a) => {
    a.onplay = () => set(true);
    a.onpause = a.onended = () => set(false);
    a.ontimeupdate = () => ((bar.value = (1000 * a.currentTime) / (isFinite(a.duration) ? a.duration : m.vs || 1)), (t.textContent = secs(a.currentTime)));
    set(!a.paused);
  };
  if (sound?.id === m.id) tie(sound.a);
  btn.onclick = async () => {
    if (sound?.id !== m.id) {
      const u = await load(m);
      if (!u) return;
      sound?.a.pause();
      sound = { id: m.id, a: new Audio(u) };
      tie(sound.a);
      // The picture was drawn again while it came down.
      bubbles.delete(m.id);
      render();
    }
    sound.a.paused ? sound.a.play().catch(() => toast("This browser can't play it. Listen on your phone.")) : sound.a.pause();
  };
  bar.oninput = () => sound?.id === m.id && (sound.a.currentTime = (bar.value / 1000) * (isFinite(sound.a.duration) ? sound.a.duration : m.vs || 0));
  return h('div', {}, md.audio && h('b', {}, md.name ?? 'Audio'), h('div.voice', {}, btn, bar, t));
}

const cleanName = (n) => String(n ?? '').replace(/[\u0000-\u001f<>:"/\\|?*\u202a-\u202e\u2066-\u2069]/g, '_').slice(-120) || 'file';
async function save(m) {
  const u = await load(m);
  if (!u) return;
  const ext = { 'image/jpeg': 'jpg', 'image/png': 'png', 'image/webp': 'webp', 'image/gif': 'gif', 'video/mp4': 'mp4' }[core.typeOf(m.md)] ?? 'bin';
  const a = h('a', { href: u, download: m.md?.name ? cleanName(m.md.name) : `BAATLY_${new Date(m.at).toISOString().slice(0, 10)}.${ext}` });
  document.body.append(a);
  a.click();
  a.remove();
}
function view(c, m, url) {
  const film = m.k === 9;
  const d = dialog(h('div.bar2', {}, h('button.icon', { 'aria-label': 'Save', title: 'Save', onclick: () => save(m) }, icon('download', 25)), h('button.icon', { 'aria-label': 'Close', title: 'Close', onclick: () => d.close() }, icon('close', 25))),
    h('div.see', { onclick: (e) => e.target.className === 'see' && d.close() }, film ? h('video', { src: url, controls: true, autoplay: true }) : h('img', { src: url, alt: 'Photo' })));
  d.classList.add('view');
}

const answer = (m) => ((reply = m), ui.over?.(), ui.text?.focus());
const EMOJI = ['❤️', '👍', '😂', '😮', '😢', '🙏'];
function acts(c, m) {
  if (!m.s && m.me) return null;
  const no = core.canWrite(c);
  const all = (e) => menu(e.currentTarget, [
    !no && ['reply', 'Reply', () => answer(m)],
    (!m.k || m.t.trim()) && !(m.md?.sp && !m.shown && !m.me) && ['content_copy', 'Copy', () => navigator.clipboard.writeText(m.t.startsWith('↪ ') ? m.t.slice(m.t.indexOf('\n') + 1) : m.t).then(() => toast('Copied'), () => toast("Couldn't copy"))],
    m.md?.id && [1, 2, 3, 9].includes(m.k) && !m.md.once && !m.md.stk && ['download', 'Save', () => save(m)],
    more.mayForward(m) && ['forward', 'Forward', () => more.forward([m])],
    [m.st ? 'star' : 'star_border', m.st ? 'Unstar' : 'Star', () => more.starOne(c, m)],
    ['check_box', 'Select', () => more.select(c, m)],
    core.young(m) && !m.k && !m.md?.mr && !no && ['edit', 'Edit', () => editIt(c, m)],
    core.young(m) && !no && ['delete', 'Delete for everyone', async () => {
      if (await ask('Delete for everyone?', 'It is removed from every phone in this chat.', 'Delete', true)) core.deleteForAll(c, m).catch((x) => toast(why(x)));
    }, 1],
    ['remove_circle_outline', 'Delete for me', () => more.dropOne(c, m), 1],
  ], !no && h('div.emo', { role: 'group', 'aria-label': 'React' }, EMOJI.map((x) => h('button' + (m.r === x ? '.on' : ''), { 'aria-label': `React ${x}`, onclick: () => (menuNow?.(), core.react(c, m, x)) }, x))));
  return h('div.acts', {}, !no && h('button', { 'aria-label': 'Reply', title: 'Reply', onclick: () => answer(m) }, icon('reply', 22)), h('button', { 'aria-label': 'Message options', title: 'Options', onclick: all }, icon('expand_more', 23)));
}
function editIt(c, m) {
  const q = m.t.startsWith('↪ ') ? m.t.slice(0, m.t.indexOf('\n') + 1) : '';
  const t = h('textarea', { 'aria-label': 'Message', value: m.t.slice(q.length) });
  const d = dialog(h('h2', {}, 'Edit message'), t, h('div.do', {}, h('button.btn.soft', { onclick: () => d.close() }, 'Cancel'), h('button.btn', { onclick: async (e) => {
    const v = t.value.trim();
    if (!v) return;
    e.currentTarget.disabled = true;
    await core.edit(c, m, q + v).catch((x) => toast(why(x)));
    d.close();
  } }, 'Save')));
  t.focus();
}

// ------------------------------------------------------------------ sending files
const PHOTO = /^image\/(jpeg|png|webp|gif|avif|bmp)$/;
const drawn = (src, w, hgt) => {
  const k = h('canvas');
  k.width = w;
  k.height = hgt;
  k.getContext('2d').drawImage(src, 0, 0, w, hgt);
  return k;
};
const toBlob = (k, type, q) => new Promise((r) => k.toBlob(r, type, q));
const mini = (src, w, hgt, to) => drawn(src, to, Math.max(1, Math.round((to * hgt) / w))).toDataURL('image/png').split(',')[1];

/** [details, file] as the phone app makes them. */
async function prepare(f) {
  const name = f.name || 'photo.png', type = f.type || 'application/octet-stream';
  if (PHOTO.test(type)) {
    try {
      const b = await createImageBitmap(f);
      const md = { type: 'image', name, mime: type, thumb: mini(b, b.width, b.height, 36), w: b.width, h: b.height };
      if (type === 'image/gif') return [{ ...md, gif: true }, f];
      // Drawn again: smaller, and without the place it was taken at.
      const s = Math.min(1, 2560 / Math.max(b.width, b.height)), out = await toBlob(drawn(b, Math.round(b.width * s), Math.round(b.height * s)), 'image/webp', 0.86);
      if (out?.type === 'image/webp') return [{ ...md, name: name.replace(/\.\w+$/, '') + '.webp', mime: 'image/webp', w: Math.round(b.width * s), h: Math.round(b.height * s) }, out];
      const jpg = await toBlob(drawn(b, Math.round(b.width * s), Math.round(b.height * s)), 'image/jpeg', 0.88);
      return [{ ...md, name: name.replace(/\.\w+$/, '') + '.jpg', mime: 'image/jpeg' }, jpg];
    } catch {} // not a picture after all
  }
  if (type.startsWith('video/')) {
    const url = URL.createObjectURL(f);
    try {
      const v = h('video', { muted: true, preload: 'auto' });
      v.muted = true;
      v.src = url;
      await Promise.race([new Promise((ok, no) => ((v.onloadeddata = ok), (v.onerror = no))), wait(6000).then(() => Promise.reject())]);
      return [{ type: 'video', name, mime: type, thumb: mini(v, v.videoWidth, v.videoHeight, 48), w: v.videoWidth, h: v.videoHeight, dur: Math.round(v.duration) || 0 }, f];
    } catch {} finally {
      URL.revokeObjectURL(url);
    }
  }
  return [{ type: 'doc', name, mime: type, size: f.size }, f];
}

function offer(c, files) {
  files = files.filter((f) => f.size > 0).slice(0, 30);
  if (!files.length) return toast('That file is empty.');
  const no = core.canWrite(c);
  if (no) return toast(no);
  const urls = [];
  const say = h('textarea', { rows: 2, placeholder: 'Add a caption', 'aria-label': 'Caption' });
  const go = h('button.btn', { onclick: async () => {
    go.disabled = true;
    let t = say.value.trim();
    for (const f of files) {
      const [md, file] = await prepare(f);
      core.send(c, t, md, file);
      t = '';
    }
    atEnd = true;
    d.close();
  } }, 'Send');
  const d = dialog(h('h2', {}, `Send to ${c.name}`), h('div.send', {},
    h('div.files', {}, files.map((f) => {
      const p = PHOTO.test(f.type) && URL.createObjectURL(f);
      if (p) urls.push(p);
      return h('div', { title: f.name }, h('span', {}, p ? h('img', { src: p, alt: '' }) : icon(f.type.startsWith('video/') ? 'videocam' : f.type === 'application/pdf' ? 'picture_as_pdf' : 'insert_drive_file', 38)), f.name || 'Photo');
    })), files.every((f) => PHOTO.test(f.type) || f.type.startsWith('video/')) && say), h('div.do', {}, h('button.btn.soft', { onclick: () => d.close() }, 'Cancel'), go));
  d.addEventListener('close', () => urls.forEach((u) => URL.revokeObjectURL(u)));
  go.focus();
}

let over = 0, dropEl;
const hasFiles = (e) => [...(e.dataTransfer?.types ?? [])].includes('Files');
addEventListener('dragenter', (e) => {
  if (!hasFiles(e)) return;
  e.preventDefault();
  const c = st.chats.get(st.open);
  if (++over > 1 || !c || core.closed(c) || core.canWrite(c) || !ui?.root.isConnected) return;
  dropEl = h('div.drop', {}, icon('upload_file', 52), `Drop to send to ${c.name}`);
  ui.pane.append(dropEl);
});
addEventListener('dragleave', (e) => hasFiles(e) && (over = Math.max(0, over - 1)) === 0 && dropEl?.remove());
addEventListener('dragover', (e) => hasFiles(e) && e.preventDefault());
addEventListener('drop', (e) => {
  if (!hasFiles(e)) return;
  e.preventDefault(); // never leave the page for a file dropped beside the chat
  over = 0;
  dropEl?.remove();
  const c = st.chats.get(st.open);
  if (c && !core.closed(c)) offer(c, [...e.dataTransfer.files]);
});

// ------------------------------------------------------------------ emoji and stickers
const FACES = '😀 😃 😄 😁 😆 😅 😂 🤣 🥲 😊 😇 🙂 🙃 😉 😌 😍 🥰 😘 😗 😋 😛 😜 🤪 🤨 🧐 🤓 😎 🥳 😏 😒 😞 😔 😟 😕 🙁 😣 😖 😫 😩 🥺 😢 😭 😤 😠 😡 🤬 🤯 😳 🥵 🥶 😱 😨 😰 😥 🤗 🤔 🤭 🤫 😶 😐 😑 😬 🙄 😯 😮 😴 🤤 🤐 🤢 🤧 😷 🤒 🤑 😈 👻 💀 👍 👎 👌 ✌️ 🤞 🤟 🤘 🤙 👈 👉 👆 👇 ✋ 👋 🤝 👏 🙌 🙏 💪 ❤️ 🧡 💛 💚 💙 💜 🖤 🤍 💔 💕 💖 💘 💯 💥 💫 🔥 ✨ ⭐ 🌙 ☀️ 🌧️ 🌈 🌹 🌸 🌻 🎉 🎊 🎂 🎁 🎈 🏆 🏏 ⚽ 🎵 ☕ 🍕 🍔 🍟 🍿 🍩 🍫 🍎 🥭 🍺 🥂 🚀 ✈️ 🚗 🏍️ 🏠 💼 💰 💸 📱 💻 📞 📷 📌 ✅ ❌ ❓ ❗ 🇮🇳 🪔 🎆 👑 💍 🐶 🐱 🐼 🦁 🐵 🦋'.split(' ');
let packs; // [title, folder, [{ name, labels, files }]]
const loadPacks = async () =>
  (packs ??= await Promise.all([['Stickers', 'still'], ['Animated', 'motion'], ['Baatu & Lyra', 'duo']].map(async ([t, f]) => {
    const r = await fetch(`/stickers/${f}/list.json`);
    if (!r.ok) throw new Error('no stickers');
    return [t, f, await r.json()];
  })).catch((e) => ((packs = null), Promise.reject(e))));

function pickers(box, c, text) {
  let tab = 0, at = 0;
  const top = h('div.kinds', { role: 'tablist' }), strip = h('div.packs', {}), grid = h('div.grid', {});
  const add = (e) => {
    text.setRangeText(e, text.selectionStart, text.selectionEnd, 'end');
    text.dispatchEvent(new Event('input'));
  };
  const draw = async () => {
    top.replaceChildren(...['Emoji', 'Stickers', 'Animated', 'Baatu & Lyra'].map((t, i) => h('button' + (i === tab ? '.on' : ''), { role: 'tab', 'aria-selected': String(i === tab), onclick: () => ((tab = i), (at = 0), draw()) }, t)));
    grid.className = tab ? 'grid big' : 'grid';
    strip.hidden = !tab;
    if (!tab) return grid.replaceChildren(...FACES.map((e) => h('button', { 'aria-label': e, onclick: () => add(e) }, e)));
    const mine = tab;
    let all;
    try {
      all = (await loadPacks())[tab - 1][2];
    } catch {
      return grid.replaceChildren(h('p.none', {}, "Couldn't load the stickers. Check your internet."));
    }
    if (mine !== tab) return;
    strip.replaceChildren(...all.map((p, i) => h('button' + (i === at ? '.on' : ''), { 'aria-label': p.name, title: p.name, onclick: () => ((at = i), draw()) }, h('img', { src: core.stickerUrl(p.files[0]), alt: '', loading: 'lazy' }))));
    grid.replaceChildren(...all[at].files.map((f, i) => h('button', { 'aria-label': all[at].labels[i], title: all[at].labels[i], onclick: () => {
      atEnd = true;
      core.send(c, '', { type: 'image', stk: true, bs: f, name: 'sticker.webp', mime: 'image/webp' });
    } }, h('img', { src: core.stickerUrl(f), alt: '' }))));
  };
  box.replaceChildren(top, strip, grid);
  draw();
}

async function record(c, line, text) {
  const type = ['audio/mp4;codecs=mp4a.40.2', 'audio/mp4', 'audio/webm;codecs=opus', 'audio/ogg;codecs=opus'].find((t) => window.MediaRecorder?.isTypeSupported(t));
  let mic;
  try {
    if (!type) throw 0;
    mic = await navigator.mediaDevices.getUserMedia({ audio: { echoCancellation: true, noiseSuppression: true } });
  } catch {
    return toast('Allow the microphone for this page to record.');
  }
  const r = new MediaRecorder(mic, { mimeType: type, audioBitsPerSecond: 48_000 }), parts = [], from = Date.now(), t = h('span', {}, '0:00');
  r.ondataavailable = (e) => e.data.size && parts.push(e.data);
  let keep = false;
  const end = (yes) => ((keep = yes), r.state !== 'inactive' && r.stop());
  const own = ui.write, bar = h('div.line', {}, h('button.round', { 'aria-label': 'Delete recording', onclick: () => end(false) }, icon('delete', 25)), h('div.rec', { role: 'status' }, h('i'), 'Recording', t), h('button.round.go', { 'aria-label': 'Send', onclick: () => end(true) }, icon('arrow_upward', 26)));
  const tickT = setInterval(() => {
    t.textContent = secs((Date.now() - from) / 1000);
    if (!bar.isConnected) end(false); // another chat was opened
  }, 300);
  r.onstop = () => {
    clearInterval(tickT);
    mic.getTracks().forEach((x) => x.stop());
    if (own.isConnected) bar.replaceWith(line), text.focus();
    const dur = Math.round((Date.now() - from) / 1000);
    if (!keep || dur < 1) return;
    const mime = type.split(';')[0], blob = new Blob(parts, { type: mime });
    core.send(c, '', { type: 'voice', name: `voice.${{ 'audio/mp4': 'm4a', 'audio/webm': 'webm', 'audio/ogg': 'ogg' }[mime]}`, mime, dur }, blob);
    atEnd = true;
  };
  line.replaceWith(bar);
  r.start(1000);
}

addEventListener('keydown', (e) => {
  if (!ui || !st.me || document.querySelector('dialog')) return;
  const c = st.chats.get(st.open), k = e.key.toLowerCase(), go = (f) => (e.preventDefault(), f());
  if (e.ctrlKey && !e.altKey && !e.shiftKey && k === 'k') return go(() => (setTab('chats'), ui.search.focus(), ui.search.select()));
  if (e.ctrlKey && e.altKey && k === 'n') return go(newChat);
  if (e.ctrlKey && e.altKey && k === 'g') return go(more.newGroup);
  if (c && e.ctrlKey && e.shiftKey && k === 'f') return go(() => core.closed(c) || more.openSearch(c));
  if (c && e.ctrlKey && e.altKey && k === 'i') return go(() => more.openInfo(c));
  if (c && e.ctrlKey && e.altKey && k === 'm') return go(() => more.quickMute(c));
  if (e.altKey && !e.ctrlKey && (k === 'arrowup' || k === 'arrowdown') && tab === 'chats') {
    const l = [...ui.list.querySelectorAll('.row')], i = l.findIndex((x) => x.classList.contains('on')) + (k === 'arrowup' ? -1 : 1);
    return go(() => l[Math.max(0, i)]?.click());
  }
  if (e.key !== 'Escape') return;
  if (more.picking(c)) return more.endPick();
  if (more.panel()) return more.closeInfo();
});
addEventListener('keydown', (e) => {
  if (e.key === 'Escape' && !e.defaultPrevented && !gone && st.open && !document.querySelector('dialog') && !reply && document.activeElement?.tagName !== 'INPUT') openChat(null);
});

// ------------------------------------------------------------------ start
let gone = false; // this Esc has closed something already
addEventListener('keydown', (e) => (gone = e.key === 'Escape' && !!(more.panel() || more.picking(st.chats.get(st.open)))), true);
more.setup({
  h, icon, avatar, toast, dialog, ask, menu, muted, why, short, cleanName, load, view, save, voice, thumb, size, shortDay, dayName, callWords, blockedOrHidden, thisComputer, logOut, help, alertsOn, goTo, again, COUNTRIES, drawCode,
  render, openChat,
  place: (e) => (ui.root.append(e), render()),
  backToList: () => ((deep = false), render()),
});
updates.setup({
  h, icon, avatar, toast, dialog, ask, menu, why, short, words, load, view, save, prepare, drawn, clock, shortDay, dayName, render, openChat,
  closeMenu: () => menuNow?.(),
  backToList: () => ((deep = false), render()),
});
calls.setup({
  h, icon, avatar, toast, dialog, render, blockedOrHidden, message: tellMe,
  openChat: (id) => st.chats.has(id) && !st.chats.get(id).hide && (openChat(id), render()),
  /** The chat with this person. */
  open: async (peer) => {
    const c = await core.chatWith(peer).catch(() => null);
    if (c && !c.hide) openChat(c.id), render();
  },
});
desk?.onOpen(({ chat }) => st.chats.has(chat) && (openChat(chat), render()));
desk?.onReply(({ chat, text }) => {
  const c = st.chats.get(chat);
  if (!c || core.canWrite(c)) return;
  core.send(c, text);
  core.markRead(c);
});
core.listen(render, (reason) => {
  told.clear();
  updates.close();
  updates.forget();
  calls.drop();
  more.closeInfo();
  menuNow?.();
  document.querySelectorAll('dialog').forEach((d) => d.close());
  drafts.clear();
  rows.clear();
  bubbles.clear();
  ui = null;
  find = '';
  archived = false;
  sound?.a.pause();
  sound = null;
  login(reason === 'phone' ? 'Logged out from your phone' : reason === 'session' ? 'You are logged out. Link this computer again.' : 'Logged out');
});

async function main() {
  if (!(await C.supported())) {
    app.replaceChildren(h('main.plain', {}, logo(64), h('h1', {}, 'Please update your browser'), h('p', {}, 'BAATLY Web needs a newer version of Chrome, Edge, Firefox or Safari to encrypt your messages.')));
    return;
  }
  // One window at a time: two would both take the messages.
  const hold = (o) => navigator.locks.request('baatly', o, (l) => (l ? (go(), new Promise(() => {})) : other()));
  const other = () => app.replaceChildren(h('main.plain', {}, logo(64), h('h1', {}, 'BAATLY is open in another window'), h('p', {}, 'Use it there, or continue here.'), h('p', {}, h('button.btn', { onclick: () => hold({ steal: true }).catch(taken) }, 'Use here'))));
  const taken = () => (turn++, calls.drop(), core.stop(), other());
  const go = async () => {
    try {
      if ((await store.unlockStore()) && (st.me || (await core.load()))) return core.start(), render();
    } catch (e) {
      console.warn('could not open what was here', e?.name);
      await fetch('/v1/auth/logout', { method: 'POST', body: '{}' }).catch(() => {});
      await store.wipe().catch(() => {});
    }
    login();
  };
  hold({ ifAvailable: true }).catch(taken);
}
main();
