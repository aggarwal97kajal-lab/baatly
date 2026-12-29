import * as core from './core.js';
import * as calls from './calls.js';

// Everything around the chats: the bar on the left, calls, media, settings, and what can be done with a chat.
const { st, act } = core;
let u; // small parts from ui.js: h, icon, avatar, toast, dialog, ask, menu, ...
export const setup = (parts) => {
  u = parts;
  core.saved((x) => u.toast(x.ok ? `${x.n} is saved on your phone` : x.wait ? `Open BAATLY on your phone to save ${x.n}` : `Couldn't save ${x.n}. Allow BAATLY to use the contacts on your phone.`));
};
const desk = window.baatly;
const API_SITE = 'https://baatly-api.baatly.workers.dev';
const kept = (k) => {
  try {
    return localStorage.getItem(k);
  } catch {
    return null;
  }
};
const keepIt = (k, v) => {
  try {
    v ? localStorage.setItem(k, v) : localStorage.removeItem(k);
  } catch {}
};
const all = () => [...st.chats.values()].filter((c) => !c.hide);
const real = (c) => c.msgs.filter((m) => !m.dl && !m.bad && m.k !== 4);
const tried = async (f) => {
  try {
    return (await f()) ?? true;
  } catch (e) {
    u.toast(u.why(e));
    return false;
  }
};

// ------------------------------------------------------------------ how it looks
/** 'light', 'dark' or as the computer has it. */
export const look = () => kept('look') ?? 'auto';
export function setLook(v) {
  v && keepIt('look', v === 'auto' ? '' : v);
  look() === 'auto' ? delete document.documentElement.dataset.look : (document.documentElement.dataset.look = look());
}
setLook();
// The colours of the phone app (lib/theme/palettes.dart): name, on light, on dark, dark letters on it.
const PALETTES = [['Mitti', 'B84A33', 'A8432E'], ['Neem', '1F8A70', '2BA37F'], ['Neel', '2F5BD3', '4A74E8'], ['Jamun', '7B4FC9', '9466E0'], ['Gulabi', 'C9446E', 'E05C86'], ['Samundar', '0E8C9B', '14A7B8'], ['Kesar', 'E06C00', 'F57C00'], ['Aam', 'C99500', 'F2B705', 1], ['Lal', 'C62828', 'E53935'], ['Coffee', '7E4E33', 'A0694A'], ['Pista', '5F8226', '7FA33A'], ['Aasmaan', '0A84C6', '29A3E0'], ['Indigo', '4A55C4', '6673E0'], ['Rani', 'A12483', 'C2389F'], ['Sona', 'A8821F', 'D4A93C', 1], ['Graphite', '566570', '8A9AA6'], ['Gulmohar', 'E5533D', 'FF6F59'], ['Mehroon', 'A3324F', 'C2456A'], ['Lavender', '7C5FD6', 'A68BEB'], ['Mint', '13A57A', '2FCB98'], ['Chandan', '9C7445', 'C9A06E'], ['Sage', '5E7D66', '8AA892'], ['Sunset', 'E0566E', 'FF7E5F'], ['Ocean', '1F6FD0', '3B8BEB'], ['Aurora', '6A45C4', '8A63D8'], ['Aam Ras', 'E0661A', 'F79A2E']];
export function paint(pane, c) {
  const p = c && Number.isInteger(c.tp) && c.tp > 0 ? PALETTES[c.tp] : null;
  for (const [k, v] of Object.entries({ '--pl': p && `#${p[1]}`, '--pd': p && `#${p[2]}`, '--po': p && (p[3] ? '#1A1A1A' : '#fff'), '--seen': p && (p[3] ? '#1677D8' : parseInt(String(p[1]).slice(-2), 16) > parseInt(String(p[1]).slice(-6, -4), 16) && '#9FDCFF') })) v ? pane.style.setProperty(k, v) : pane.style.removeProperty(k);
  pane.classList.toggle('own', !!p);
}

// ------------------------------------------------------------------ choices about one chat
const pickOne = (title, items, now, text) =>
  new Promise((ok) => {
    let said;
    const d = u.dialog(u.h('h2', {}, title), text && u.h('p', {}, text), u.h('div.opts', {}, items.map(([t, v]) => u.h('button' + (v === now ? '.on' : ''), { onclick: () => ((said = [v]), d.close()) }, u.icon(v === now ? 'check' : 'chevron_right', 21), t))), u.h('div.do', {}, u.h('button.btn.soft', { onclick: () => d.close() }, 'Cancel')));
    d.addEventListener('close', () => ok(said));
  });
async function mute(c) {
  if (u.muted(c)) return act(c, 'mute', 0), u.toast('Notifications are on again');
  const r = await pickOne('Mute notifications', [['8 hours', 8], ['1 week', 168], ['Always', -1]], null, 'You still get the messages, without a sound or an alert, here and on your phone.');
  if (r) act(c, 'mute', r[0] < 0 ? -1 : core.now() + r[0] * 3600_000), u.toast('Muted');
}
export const quickMute = mute;
const TIMES = [['Off', 0], ['24 hours', 86400], ['7 days', 604800], ['90 days', 7776000]];
const timeName = (s) => TIMES.find((x) => x[1] === (s ?? 0))?.[0] ?? `${Math.round(s / 3600)} hours`;
async function vanish(c) {
  const r = await pickOne('Disappearing messages', TIMES, c.dis ?? 0, 'New messages in this chat go away for both of you after this time.');
  if (r) act(c, 'dis', r[0]);
}
async function lists(c) {
  const h = u.h, names = [...new Set([...st.chats.values()].flatMap((x) => x.ls ?? []))].sort((a, b) => a.localeCompare(b));
  const own = h('input', { placeholder: 'New list, like Family', 'aria-label': 'New list', maxlength: 40 });
  const box = h('div', {}), draw = () => box.replaceChildren(...names.map((n) => h('label.set', {}, h('span', {}, h('b', {}, n)), h('input', { type: 'checkbox', role: 'switch', checked: (c.ls ?? []).includes(n), onchange: (e) => act(c, 'list', e.target.checked, { n }) }))));
  const d = u.dialog(h('h2', {}, 'Add to list'), h('p', {}, 'Lists are filters above your chats.'), box, h('form.add', { onsubmit: (e) => {
    e.preventDefault();
    const n = own.value.trim();
    if (!n) return;
    if (!names.includes(n)) names.push(n);
    act(c, 'list', true, { n });
    own.value = '';
    draw();
  } }, own, h('button.btn.soft', {}, 'Add')), h('div.do', {}, h('button.btn', { onclick: () => d.close() }, 'Done')));
  draw();
}
function theme(c) {
  const h = u.h, box = h('div.pal', {});
  const draw = () => box.replaceChildren(...PALETTES.map(([n, l], i) => {
    const b = h('button' + ((c.tp ?? 0) === i ? '.on' : ''), { title: n, 'aria-label': n, 'aria-pressed': String((c.tp ?? 0) === i), onclick: () => (act(c, 'theme', i || null), draw()) }, (c.tp ?? 0) === i && u.icon('check', 24));
    b.style.background = `#${l}`;
    return b;
  }));
  draw();
  const d = u.dialog(h('h2', {}, 'Chat theme'), h('p', {}, 'Only you see it, here and on your phone.'), box, h('div.do', {}, h('button.btn', { onclick: () => d.close() }, 'Done')));
}
/** All of it as text, the way the phone app writes it. */
function exportChat(c) {
  const line = (m) => `${new Date(m.at).toLocaleString([], { dateStyle: 'short', timeStyle: 'short' })} - ${m.k === 4 ? '' : `${m.me ? st.me.name || 'You' : core.nameOf(m.f ?? c.peer, c)}: `}${m.k === 4 ? m.t : m.k ? `${u.short(m, c)}${m.t && m.k !== 10 && !u.short(m, c).includes(m.t) ? `\n${m.t}` : ''}` : m.dl ? 'This message was deleted' : m.t}`;
  const url = URL.createObjectURL(new Blob(['\ufeff', c.msgs.map(line).join('\r\n')], { type: 'text/plain' }));
  u.h('a', { href: url, download: `BAATLY chat with ${u.cleanName(c.name)}.txt` }).click();
  setTimeout(() => URL.revokeObjectURL(url), 60_000);
  u.toast('Saved as text. Photos and older messages are on your phone.');
}
async function blockIt(c) {
  if (c.blk) return tried(() => core.block(c, false)).then((ok) => ok && u.toast(`${c.name} is unblocked`));
  if (await u.ask(`Block ${c.name}?`, "They can't call you or send you messages any more. They are not told.", 'Block', true)) (await tried(() => core.block(c, true))) && u.toast(`${c.name} is blocked`);
}
function reportIt(c) {
  const h = u.h, also = h('input', { type: 'checkbox', role: 'switch', checked: true }), stop = h('input', { type: 'checkbox', role: 'switch', checked: true });
  const go = h('button.btn.bad', { onclick: async () => {
    go.disabled = true;
    if (await tried(async () => (await core.report(c, also.checked), stop.checked && !c.blk && (await core.block(c, true))))) u.toast('Thank you. We will look at it.'), d.close();
    go.disabled = false;
  } }, 'Report');
  const d = u.dialog(h('h2', {}, `Report ${c.name}?`), h('p', {}, 'Tell BAATLY about spam or abuse. They are not told.'), h('label.set', {}, h('span', {}, h('b', {}, 'Send their last 5 messages'), h('small', {}, 'So that someone can see what happened')), also), h('label.set', {}, h('span', {}, h('b', {}, 'Block them too')), stop), h('div.do', {}, h('button.btn.soft', { onclick: () => d.close() }, 'Cancel'), go));
}
const wipeIt = async (c) => (await u.ask('Clear this chat?', 'All its messages are deleted here and on your phone. The others keep theirs.', 'Clear chat', true)) && act(c, 'clear', true);
const removeIt = async (c) => (await u.ask(`Delete ${c.gid ? `"${c.name}"` : `the chat with ${c.name}`}?`, 'It goes away here and on your phone, with its messages.', 'Delete', true)) && (act(c, 'del', true), closeInfo());
const leaveIt = async (c) => (await u.ask(`Leave "${c.name}"?`, 'You get no more messages from this group.', 'Leave group', true)) && tried(() => core.leave(c));
const lockIt = async (c) => (await u.ask('Lock this chat?', 'It disappears from your computers. On your phone it is under Locked chats, behind your fingerprint.', 'Lock chat')) && (act(c, 'lock', true), closeInfo());
const link = (video) => `${API_SITE}/c/${st.me.id}${video ? '?v=1' : ''}`;
async function callLink(c) {
  const r = await pickOne('Send call link', [['Video call', true], ['Voice call', false]], null, 'Whoever opens it on their phone calls you.');
  if (r) core.send(c, `Join my BAATLY ${r[0] ? 'video' : 'voice'} call: ${link(r[0])}`);
}

/** Everything the three dots in a chat offer. */
export function chatMenu(at, c) {
  const me = core.isMe(c), p = !!c.peer && !me, w = !me && !core.canWrite(c), shut = core.closed(c);
  u.menu(at, [
    ['info', p || me ? 'Contact info' : 'Group info', () => openInfo(c)],
    !shut && ['search', 'Search', () => openSearch(c)],
    !shut && ['check_box', 'Select messages', () => select(c)],
    [u.muted(c) ? 'notifications' : 'notifications_off', u.muted(c) ? 'Unmute notifications' : 'Mute notifications', () => mute(c)],
    p && !shut && ['timer', 'Disappearing messages', () => vanish(c)],
    ['lock', 'Lock chat', () => lockIt(c)],
    ['palette', 'Chat theme', () => theme(c)],
    [c.fav ? 'favorite' : 'favorite_border', c.fav ? 'Remove from favourites' : 'Add to favourites', () => act(c, 'fav', !c.fav)],
    ['playlist_add', 'Add to list', () => lists(c)],
    !shut && ['ios_share', 'Export chat', () => exportChat(c)],
    ['close', 'Close chat', () => u.openChat(null)],
    w && ['link', 'Send call link', () => callLink(c)],
    p && ['flag', 'Report', () => reportIt(c)],
    p && ['block', c.blk ? 'Unblock' : 'Block', () => blockIt(c)],
    ['remove_circle_outline', 'Clear chat', () => wipeIt(c), 1],
    !me && (p || c.left ? ['delete', 'Delete chat', () => removeIt(c), 1] : ['logout', 'Leave group', () => leaveIt(c), 1]),
  ]);
}
/** On a chat in the list, with the right mouse button. */
export function rowMenu(at, c) {
  u.menu(at, [
    ['push_pin', c.pinned ? 'Unpin' : 'Pin', () => act(c, 'top', !c.pinned)],
    ['archive', c.archived ? 'Unarchive' : 'Archive', () => act(c, 'arch', !c.archived)],
    [u.muted(c) ? 'notifications' : 'notifications_off', u.muted(c) ? 'Unmute' : 'Mute', () => mute(c)],
    [c.fav ? 'favorite' : 'favorite_border', c.fav ? 'Remove from favourites' : 'Add to favourites', () => act(c, 'fav', !c.fav)],
    ['playlist_add', 'Add to list', () => lists(c)],
    c.unread ? ['done_all', 'Mark as read', () => core.markRead(c)] : ['forum', 'Mark as unread', () => act(c, 'unread', true)],
    ['lock', 'Lock chat', () => lockIt(c)],
    !core.isMe(c) && ['delete', c.gid && !c.left ? 'Leave group' : 'Delete chat', () => (c.gid && !c.left ? leaveIt(c) : removeIt(c)), 1],
  ]);
}

// ------------------------------------------------------------------ the panel on the right
let side = null; // { kind: 'info' | 'search' | 'media', c, e }
export const panel = () => side?.e ?? null;
export function closeInfo() {
  if (!side) return;
  side.e.remove();
  side = null;
  u.render();
}
function put(kind, c, title, ...body) {
  side?.e.remove();
  const back = kind === 'media' || kind === 'star';
  side = { kind, c, e: u.h('aside.info', { 'aria-label': title }, u.h('header', {}, u.h('button.icon', { 'aria-label': back ? 'Back' : 'Close', onclick: () => (back ? openInfo(c) : closeInfo()) }, u.icon(back ? 'arrow_back' : 'close', 23)), u.h('b', {}, title)), ...body) };
  u.place(side.e);
}
/** Another chat is open now, or this one changed. */
export function follow(c) {
  if (!side) return;
  if (!c || c.hide) return closeInfo();
  if (side.c.id !== c.id) return side.kind === 'search' ? openSearch(c) : openInfo(c);
  side.c = c;
  if (side.kind === 'info' && side.sig !== sig(c)) openInfo(c);
}
const sig = (c) => JSON.stringify([c.name, c.about, c.mute, c.dis, c.fav, c.ls, c.blk, c.left, c.mem, c.adm, c.pv, c.desc, c.msgs.length, core.faceOf(c), c.presence]);
const line = (i, t, f, { sub, end, bad } = {}) => u.h('button.it' + (bad ? '.bad' : ''), { onclick: f }, u.icon(i, 23), u.h('span', {}, t, sub && u.h('small', {}, sub)), end);
const tall = (n, on, f) => u.h('input', { type: 'checkbox', role: 'switch', 'aria-label': n, checked: on, onchange: f });

export function openInfo(c) {
  const h = u.h, me = core.isMe(c), p = !!c.peer, shut = core.closed(c), admin = !p && !c.left && (c.adm ?? []).includes(st.me.id), pics = real(c).filter((m) => (m.k === 2 && !m.md?.stk && !m.md?.once) || (m.k === 9 && !m.md?.once)).reverse();
  const count = real(c).filter((m) => [2, 3, 9].includes(m.k) && !m.md?.stk && !m.md?.once).length + links(c).length;
  const face = u.avatar(c, '.xl'), more = h('div', {});
  const scroll = side?.kind === 'info' && side.c.id === c.id ? side.e.querySelector('.inside')?.scrollTop : 0;
  put('info', c, p ? 'Contact info' : 'Group info', h('div.inside', {},
    h('div.who2', {}, face, h('h2', {}, c.name), h('p', {}, p ? c.phone || (c.un ? '@' + c.un : '') : `Group, ${(c.mem ?? []).length} members`), p && c.presence && h('p.on-text', {}, c.presence)),
    !shut && h('div.three', {}, p && !me && !c.blk && [h('button', { onclick: () => calls.start(c, false) }, u.icon('call', 24), 'Voice'), h('button', { onclick: () => calls.start(c, true) }, u.icon('videocam', 24), 'Video')], admin && h('button', { onclick: () => addPeople(c) }, u.icon('person_add', 24), 'Add'), h('button', { onclick: () => openSearch(c) }, u.icon('search', 24), 'Search')),
    (p ? c.about : c.desc) && h('p.about', {}, p ? c.about : c.desc),
    !shut && [
      line('photo_library', 'Media, links and docs', () => openMedia(c), { end: h('em', {}, String(count)) }),
      pics.length > 0 && h('div.thumbs', {}, pics.slice(0, 4).map((m) => tile(c, m))),
      line('star', 'Starred messages', () => openStars(c), { end: h('em', {}, String(c.msgs.filter((m) => m.st && !m.dl).length || '')) }),
    ],
    h('label.it', {}, u.icon('notifications', 23), h('span', {}, 'Mute notifications'), tall('Mute notifications', !!u.muted(c), (e) => (e.preventDefault(), (e.target.checked = !!u.muted(c)), mute(c)))),
    admin && line('link', 'Invite link', () => inviteLink(c), { sub: 'Anyone with the link can join' }),
    p && !me && !shut && line('timer', 'Disappearing messages', () => vanish(c), { sub: timeName(c.dis) }),
    line('palette', 'Chat theme', () => theme(c), { sub: PALETTES[c.tp ?? 0]?.[0] }),
    h('div.it.flat', {}, u.icon('lock', 23), h('span', {}, 'Encryption', h('small', {}, 'Messages and calls are end-to-end encrypted. Compare the safety number on your phone.'))),
    more,
    line(c.fav ? 'favorite' : 'favorite_border', c.fav ? 'Remove from favourites' : 'Add to favourites', () => act(c, 'fav', !c.fav)),
    line('playlist_add', 'Add to list', () => lists(c), { sub: (c.ls ?? []).join(', ') }),
    !shut && line('ios_share', 'Export chat', () => exportChat(c)),
    line('remove_circle_outline', 'Clear chat', () => wipeIt(c), { bad: 1 }),
    p && !me && [line('block', c.blk ? `Unblock ${c.name}` : `Block ${c.name}`, () => blockIt(c), { bad: 1 }), line('flag', `Report ${c.name}`, () => reportIt(c), { bad: 1 })],
    me ? null : p || c.left ? line('delete', 'Delete chat', () => removeIt(c), { bad: 1 }) : line('logout', 'Leave group', () => leaveIt(c), { bad: 1 })));
  side.sig = sig(c);
  if (scroll) side.e.querySelector('.inside').scrollTop = scroll;
  if (!p) {
    const ids = [...(c.mem ?? [])].sort((a, b) => (b === st.me.id) - (a === st.me.id) || (c.adm ?? []).includes(b) - (c.adm ?? []).includes(a) || core.nameOf(a, c).localeCompare(core.nameOf(b, c)));
    more.append(h('p.sec', {}, `${ids.length} members`), ...ids.slice(0, 300).map((id) => {
      const know = core.chatOf(id) ?? { id, peer: id, initials: core.nameOf(id, c).slice(0, 1).toUpperCase(), color: [...id].reduce((a, x) => a + x.charCodeAt(0), 0) % 7 };
      return h('button.row', { disabled: id === st.me.id, onclick: () => tried(async () => u.openChat((await core.chatWith(id)).id)) }, u.avatar(know, '.s'), h('div', {}, h('b', {}, core.nameOf(id, c))), (c.adm ?? []).includes(id) && h('span.tag', {}, 'Admin'));
    }));
  } else if (!side.asked && !me) {
    // Their number and what they wrote about themselves may have changed.
    const s = side;
    core.about(c.peer).then((x) => {
      if (side !== s) return;
      const was = sig(c);
      c.about = x.about ?? c.about;
      c.phone = x.phone || c.phone;
      c.un = x.username ?? c.un;
      if (sig(c) !== was || (x.phone && !s.e.textContent.includes(x.phone))) (openInfo(c), (side.asked = true));
    }, () => {});
  }
}

// ------------------------------------------------------------------ looking for something in a chat
let hits = '';
export function openSearch(c) {
  const h = u.h, list = h('div.inside', {});
  const draw = (q) => {
    hits = q;
    const found = q ? c.msgs.filter((m) => !m.dl && m.k !== 4 && `${m.t} ${m.md?.name ?? ''}`.toLowerCase().includes(q)).reverse() : [];
    list.replaceChildren(...(found.length ? found.slice(0, 200).map((m) => hit(c, m, q)) : [h('p.none', {}, q ? 'Nothing found. Older messages are on your phone.' : `Search in ${c.name}`)]));
  };
  const i = h('input', { type: 'search', placeholder: 'Search', 'aria-label': `Search in ${c.name}`, value: hits, oninput: () => draw(i.value.trim().toLowerCase()) });
  put('search', c, 'Search messages', h('label.find', {}, u.icon('search', 21), i), list);
  draw(hits);
  i.focus();
}
const hit = (c, m, q) => {
  const t = u.short(m, c), at = q ? t.toLowerCase().indexOf(q) : -1, from = Math.max(0, at - 30);
  return u.h('button.row.hit', { onclick: () => u.goTo(c, m) }, u.h('div', {}, u.h('p', {}, u.h('b', {}, m.me ? 'You' : core.nameOf(m.f ?? c.peer, c)), u.h('time', {}, u.shortDay(m.at))), u.h('p.last', {}, u.h('span', {}, at < 0 ? t : [from ? '…' : '', t.slice(from, at), u.h('mark', {}, t.slice(at, at + q.length)), t.slice(at + q.length)]))));
};
function openStars(c) {
  const l = c.msgs.filter((m) => m.st && !m.dl).reverse();
  put('star', c, 'Starred messages', u.h('div.inside', {}, l.length ? l.map((m) => hit(c, m)) : u.h('p.none', {}, 'Nothing starred yet. Click the arrow on a message, then Star.')));
}

// ------------------------------------------------------------------ photos, files and links
const URLS = /\bhttps?:\/\/[^\s<>"']+[^\s<>"'.,;:!?)\]]/gi;
const links = (c) => real(c).flatMap((m) => [...m.t.matchAll(URLS)].map((x) => ({ m, url: x[0] })));
function tile(c, m) {
  const md = m.md ?? {}, url = core.ready(m), film = m.k === 9;
  const b = u.h('button.pane1', { 'aria-label': film ? 'Video' : 'Photo', title: c.name, onclick: async () => {
    const x = await u.load(m);
    if (x) u.view(c, m, x);
  } }, url && !film ? u.h('img', { src: url, alt: '', loading: 'lazy' }) : u.thumb(md) ? u.h('img.th', { src: u.thumb(md), alt: '' }) : u.icon(film ? 'videocam' : 'photo', 28), film && u.h('i', {}, u.icon('play_arrow', 22)));
  if (!url && !film && !m.noFile && m.p === undefined && (md.size ?? 0) < 8e6) lazy(b, m);
  return b;
}
/** Fetched when it comes into view. */
const eye = 'IntersectionObserver' in window && new IntersectionObserver((l) => l.forEach((x) => {
  if (!x.isIntersecting) return;
  eye.unobserve(x.target);
  const m = x.target.m;
  core.fetchFile(m).then((url) => x.target.querySelector('img, svg')?.replaceWith(u.h('img', { src: url, alt: '' })), () => (m.noFile = 'On your phone'));
}), { rootMargin: '200px' });
const lazy = (e, m) => eye && ((e.m = m), eye.observe(e));
const file = (c, m, who) => {
  const n = m.md?.name ?? 'File', ext = n.split('.').pop().toUpperCase().slice(0, 4);
  return u.h('button.doc', { onclick: () => u.save(m), 'aria-label': `Download ${n}` }, u.h('span', {}, ext), u.h('div', {}, u.h('b', {}, n), u.h('small', {}, [who && c.name, u.size(m.md?.size ?? 0), u.shortDay(m.at)].filter(Boolean).join(', '))), u.icon('download', 22));
};
const KINDS = [['Photos and videos', (m) => (m.k === 2 && !m.md?.stk) || m.k === 9], ['Documents', (m) => m.k === 3], ['Links', null], ['Voice', (m) => m.k === 1]];
/** `who`: from many chats, so say which. */
function media(chats, kind, q, old, who) {
  const h = u.h, by = new Map(), name = ({ c, m, url }) => `${c.name} ${m.md?.name ?? ''} ${url ?? ''} ${m.t}`.toLowerCase();
  let l = kind === 2 ? chats.flatMap((c) => links(c).map((x) => ({ c, ...x }))) : chats.flatMap((c) => real(c).filter((m) => KINDS[kind][1](m) && !m.md?.once && !(m.md?.sp && !m.me)).map((m) => ({ c, m })));
  if (q) l = l.filter((x) => name(x).includes(q));
  l.sort((a, b) => (old ? a.m.at - b.m.at : b.m.at - a.m.at));
  const n = l.length;
  for (const x of l.slice(0, 400)) {
    const d = u.dayName(x.m.at);
    by.has(d) ? by.get(d).push(x) : by.set(d, [x]);
  }
  if (!n) return [h('p.none', {}, q ? 'Nothing found' : 'Nothing here yet')];
  return [...[...by].flatMap(([d, xs]) => [h('p.sec', {}, d), kind === 0 ? h('div.tiles', {}, xs.map(({ c, m }) => (who ? h('div', {}, tile(c, m), h('small', {}, c.name)) : tile(c, m)))) : h('div', {}, xs.map(({ c, m, url }) => (kind === 1 ? file(c, m, who) : kind === 2 ? h('div.doc', {}, h('span', {}, u.icon('link', 22)), h('div', {}, h('a', { href: url, target: '_blank', rel: 'noopener noreferrer' }, url), h('small', {}, [who && c.name, u.shortDay(m.at)].filter(Boolean).join(', '))), h('button.icon', { 'aria-label': 'Show in chat', title: 'Show in chat', onclick: () => u.goTo(c, m) }, u.icon('forum', 21))) : h('div.doc.vo', {}, h('div', {}, u.voice(m, m.md ?? {}), h('small', {}, [who && c.name, m.me ? 'You' : core.nameOf(m.f ?? c.peer, c)].filter(Boolean).join(', '))), h('button.icon', { 'aria-label': 'Show in chat', title: 'Show in chat', onclick: () => u.goTo(c, m) }, u.icon('forum', 21))))))]), h('p.none', {}, n > 400 ? 'Search to find older ones.' : 'Files older than 30 days open on your phone.')];
}
function openMedia(c) {
  const h = u.h, box = h('div.inside', {});
  let k = 0;
  const tabs = h('div.fil', {}), draw = () => {
    tabs.replaceChildren(...['Media', 'Docs', 'Links', 'Voice'].map((t, i) => h('button' + (i === k ? '.on' : ''), { 'aria-pressed': String(i === k), onclick: () => ((k = i), draw()) }, t)));
    box.replaceChildren(...media([c], k, '', false));
  };
  put('media', c, 'Media, links and docs', tabs, box);
  draw();
}
const hub = { k: 0, q: '', old: false };
export function mediaPage() {
  const h = u.h, box = h('div.inside', {}), tabs = h('div.fil', {});
  const find = h('input', { type: 'search', placeholder: 'Search name or chat', 'aria-label': 'Search media', value: hub.q, oninput: () => ((hub.q = find.value.trim().toLowerCase()), draw()) });
  const turn = h('button.icon', { onclick: () => ((hub.old = !hub.old), draw()) }, u.icon('sort', 23));
  const draw = () => {
    tabs.replaceChildren(...KINDS.map(([t], i) => h('button' + (i === hub.k ? '.on' : ''), { 'aria-pressed': String(i === hub.k), onclick: () => ((hub.k = i), draw()) }, t)));
    turn.setAttribute('aria-label', (turn.title = hub.old ? 'Newest first' : 'Oldest first'));
    box.replaceChildren(...media(all().filter((c) => !core.closed(c)), hub.k, hub.q, hub.old, true));
  };
  draw();
  return h('section.wide', { 'aria-label': 'Media' }, h('header', {}, h('h1', {}, 'Media'), h('label.find', {}, u.icon('search', 21), find), turn), tabs, box);
}

// ------------------------------------------------------------------ calls
export const allCalls = () => all().flatMap((c) => (core.closed(c) ? [] : c.msgs.filter((m) => m.k === 10).map((m) => ({ c, m })))).sort((a, b) => b.m.at - a.m.at).slice(0, 200);
const two = (c) => [u.h('button.icon', { 'aria-label': `Video call ${c.name}`, title: 'Video call', onclick: (e) => (e.stopPropagation(), calls.start(c, true)) }, u.icon('videocam', 22)), u.h('button.icon', { 'aria-label': `Voice call ${c.name}`, title: 'Voice call', onclick: (e) => (e.stopPropagation(), calls.start(c, false)) }, u.icon('call', 21))];
export function callsList(q) {
  const h = u.h, ok = (c) => !q || c.name.toLowerCase().includes(q), fav = all().filter((c) => c.fav && c.peer && !c.blk && ok(c)), l = allCalls().filter((x) => ok(x.c));
  const out = [];
  if (fav.length) out.push(h('p.sec', {}, 'Favourites'), ...fav.map((c) => h('div.row', {}, u.avatar(c), h('div', {}, h('b', {}, c.name)), two(c))));
  if (l.length) out.push(h('p.sec', {}, 'Recent'), ...l.map(({ c, m }) => h('div.row.tap', { onclick: () => u.goTo(c, m) }, u.avatar(c), h('div', {}, h('p', {}, h('b', {}, c.name), h('time', {}, u.shortDay(m.at))), h('p.last' + (m.md?.missed && !m.me ? '.miss' : ''), {}, u.icon(m.md?.missed && !m.me ? 'call_missed' : m.md?.v ? 'videocam' : 'call', 16), h('span', {}, `${m.me ? 'Outgoing, ' : ''}${u.callWords(m)}`))), c.peer && !c.blk && two(c))));
  if (!out.length) out.push(h('p.none', {}, q ? 'Nothing found' : 'No calls yet. Start one with the button above.'));
  return out;
}
export async function newCall() {
  const l = await people('New call', { one: true, ok: 'Call' });
  if (!l?.length) return;
  const r = await pickOne(`Call ${core.nameOf(l[0])}`, [['Voice call', false], ['Video call', true]]);
  if (r) tried(async () => calls.start(await core.chatWith(l[0]), r[0]));
}
export async function newLink() {
  const r = await pickOne('New call link', [['Video call', true], ['Voice call', false]], null, 'Send it to anyone. When they open it on their phone, it calls you.');
  if (!r) return;
  await navigator.clipboard.writeText(link(r[0])).then(() => u.toast('Link copied. Paste it anywhere.'), () => u.toast(link(r[0])));
}

// ------------------------------------------------------------------ people
/** Choose from my contacts. Answers with their ids. */
function people(title, { one, ok = 'Next', not = [] } = {}) {
  return new Promise((done) => {
    const h = u.h, on = new Set(), out = new Set([st.me.id, ...not]);
    let said = null;
    const ids = Object.entries(st.people).filter(([id]) => !out.has(id) && !u.blockedOrHidden(id)).sort((a, b) => a[1].localeCompare(b[1]));
    const list = h('div.list', {}), go = h('button.btn', { disabled: true, onclick: () => ((said = [...on]), d.close()) }, ok);
    const draw = (q = '') => list.replaceChildren(...(() => {
      const l = ids.filter(([, n]) => n.toLowerCase().includes(q)).slice(0, 200);
      return l.length ? l.map(([id, n]) => h('button.row', { 'aria-pressed': one ? null : String(on.has(id)), onclick: () => {
        if (one) return (said = [id]), d.close();
        on.has(id) ? on.delete(id) : on.add(id);
        go.disabled = !on.size;
        go.textContent = on.size ? `${ok} (${on.size})` : ok;
        draw(q);
      } }, u.avatar(core.chatOf(id) ?? { id, color: [...id].reduce((a, x) => a + x.charCodeAt(0), 0) % 7, initials: n.slice(0, 1).toUpperCase() }), h('div', {}, h('b', {}, n)), !one && u.icon(on.has(id) ? 'check_box' : 'check_box_outline_blank', 24, on.has(id) ? 'yes' : ''))) : [h('p.none', {}, 'Nobody found')];
    })());
    const d = u.dialog(h('h2', {}, title), h('label.find', {}, u.icon('search', 21), h('input', { type: 'search', placeholder: 'Search name', 'aria-label': 'Search name', oninput: (e) => draw(e.target.value.trim().toLowerCase()) })), list, h('div.do', {}, h('button.btn.soft', { onclick: () => d.close() }, 'Cancel'), !one && go));
    d.addEventListener('close', () => done(said));
    draw();
  });
}
export async function newGroup() {
  const ids = await people('New group');
  if (!ids?.length) return;
  const h = u.h, name = h('input.pin', { placeholder: 'Group name', 'aria-label': 'Group name', maxlength: 100 });
  const go = h('button.btn', {}, 'Create');
  const d = u.dialog(h('h2', {}, 'Name the group'), h('p', {}, ids.map((id) => core.nameOf(id)).join(', ')), h('form', { onsubmit: async (e) => {
    e.preventDefault();
    if (!name.value.trim()) return name.focus();
    go.disabled = true;
    const c = await tried(() => core.newGroup(name.value.trim(), ids));
    go.disabled = false;
    if (c) d.close(), u.openChat(c.id);
  } }, name, h('div.do', {}, h('button.btn.soft', { type: 'button', onclick: () => d.close() }, 'Cancel'), go)));
}
async function addPeople(c) {
  const ids = await people(`Add to ${c.name}`, { ok: 'Add', not: c.mem });
  if (ids?.length && (await tried(() => core.addTo(c, ids)))) u.toast('Added');
}
/** The group's link that works for everyone, made now if there is none. */
async function inviteLink(c) {
  const h = u.h, works = (l) => !l.off && (!l.expires_at || l.expires_at > core.now()) && (!l.max_uses || l.uses < l.max_uses), best = (ls) => ls.find((l) => works(l) && !l.expires_at && !l.max_uses) ?? ls.find(works);
  let l;
  if (!(await tried(async () => (l = best(await core.linksOf(c)) ?? best(await core.newLink(c)))))) return;
  const url = () => `${API_SITE}/j/${l.code}`, code = h('div.qr', {}), words = h('p.url', {}), until = h('small', {});
  const draw = () => {
    code.replaceChildren(u.drawCode(url(), 'QR code of the invite link'));
    words.textContent = url().replace('https://', '');
    until.textContent = [l.expires_at && `Works until ${new Date(l.expires_at).toLocaleString([], { dateStyle: 'medium', timeStyle: 'short' })}`, l.max_uses && `${l.uses} of ${l.max_uses} joined`].filter(Boolean).join('. ') || 'Scan with a phone camera, or share the link. New people join as members.';
  };
  const b = (i, t, f) => {
    const e = h('button', { onclick: () => f(e) }, u.icon(i, 23), h('span', {}, t));
    return e;
  };
  const copy = b('content_copy', 'Copy link', async (e) => {
    if (!(await navigator.clipboard.writeText(url()).then(() => true, () => false))) return u.toast(url());
    e.replaceChildren(u.icon('check', 23), h('span', {}, 'Copied'));
    setTimeout(() => e.replaceChildren(u.icon('content_copy', 23), h('span', {}, 'Copy link')), 2500);
  });
  const d = u.dialog(h('h2', {}, 'Invite link'), h('div.inv', {}, code, h('div', {}, h('b', {}, c.name), until)), words, h('div.three', {}, copy, b('send', 'Send in chat', async () => {
    const to = await people('Send to', { one: true });
    if (to?.length) await tried(async () => core.send(await core.chatWith(to[0]), `Join "${c.name}" on BAATLY: ${url()}`)) && u.toast('Sent');
  }), b('restart_alt', 'Reset link', async () => {
    if (!(await u.ask('Reset the link?', 'The old link stops working. Whoever joined stays in the group.', 'Reset', true))) return;
    if (await tried(async () => (await core.endLink(c, l.code), (l = best((await core.newLink(c)).filter((x) => x.code !== l.code)))))) draw(), u.toast('New link made');
  })), h('div.do', {}, h('button.btn', { onclick: () => d.close() }, 'Done')));
  draw();
}
/** What someone typed as a phone number: { countryCode, number }, or null. `cc`: chosen beside it. */
function numberIn(v, cc) {
  const num = v.replace(/[\s()-]/g, '');
  if (!/^\+?\d{6,}$/.test(num)) return null;
  if (!num.startsWith('+')) return { countryCode: `+${cc}`, number: num.replace(/^0/, '') };
  const own = u.COUNTRIES.map((y) => y[1]).sort((a, b) => b.length - a.length).find((y) => num.slice(1).startsWith(y));
  return { countryCode: `+${own ?? ''}`, number: num.slice(1 + (own?.length ?? 0)) };
}
/** With a name of their own, also in the phone's contacts. */
export function newContact() {
  const h = u.h, name = h('input.pin', { placeholder: 'Name', 'aria-label': 'Name', maxlength: 80 }), code = h('select', { 'aria-label': 'Country' }, u.COUNTRIES.map(([n, k]) => h('option', { value: k }, `${n} +${k}`))), num = h('input.pin', { type: 'tel', placeholder: 'Phone number', 'aria-label': 'Phone number', maxlength: 24 });
  const keep = h('input', { type: 'checkbox', role: 'switch', checked: true }), bad = h('p.bad', { role: 'alert' }), go = h('button.btn', {}, 'Save');
  const d = u.dialog(h('h2', {}, 'New contact'), h('form', { onsubmit: async (e) => {
    e.preventDefault();
    const n = name.value.trim(), x = numberIn(num.value, code.value);
    if (!n) return name.focus();
    if (!x) return (bad.textContent = 'Check the phone number.'), num.focus();
    bad.textContent = '';
    go.disabled = true;
    try {
      const c = await core.savePerson(n, x, keep.checked);
      d.close();
      if (c && !c.hide) u.openChat(c.id);
      u.toast(c ? (keep.checked ? 'Saving on your phone' : `${n} is on BAATLY`) : keep.checked ? `Saving on your phone. ${n} isn't on BAATLY yet.` : `${n} isn't on BAATLY yet`);
    } catch (err) {
      bad.textContent = u.why(err);
    }
    go.disabled = false;
  } }, name, h('label.pick', {}, code), num, h('label.set', {}, h('span', {}, h('b', {}, 'Save to phone'), h('small', {}, "In your phone's contacts")), keep), bad, h('div.do', {}, h('button.btn.soft', { type: 'button', onclick: () => d.close() }, 'Cancel'), go)));
}
/** By number or @username: also people who are not in my phone book. */
export function newPerson() {
  const h = u.h, code = h('select', { 'aria-label': 'Country' }, u.COUNTRIES.map(([n, k]) => h('option', { value: k }, `${n} +${k}`))), i = h('input.pin', { placeholder: '@username or phone number', 'aria-label': 'Username or phone number', maxlength: 24 }), bad = h('p.bad', { role: 'alert' }), go = h('button.btn', {}, 'Open chat');
  const pick = h('label.pick', { hidden: true }, code);
  i.oninput = () => (pick.hidden = !/^[\d\s()+-]{3,}$/.test(i.value) || i.value.trim().startsWith('+'));
  const d = u.dialog(h('h2', {}, 'Find someone'), h('p', {}, 'Anyone on BAATLY.'), h('form', { onsubmit: async (e) => {
    e.preventDefault();
    const v = i.value.trim();
    bad.textContent = '';
    go.disabled = true;
    try {
      const c = await core.person(numberIn(v, code.value) ?? { username: v.replace(/^@/, '') });
      d.close();
      c.hide ? u.toast('This chat is only on your phone') : u.openChat(c.id);
    } catch (err) {
      bad.textContent = u.why(err);
    }
    go.disabled = false;
  } }, i, pick, bad, h('div.do', {}, h('button.btn.soft', { type: 'button', onclick: () => d.close() }, 'Cancel'), go)));
}
export async function invite() {
  const t = `Let's talk on BAATLY: ${API_SITE}/get`;
  await navigator.clipboard.writeText(t).then(() => u.toast('Invitation copied. Paste it anywhere.'), () => u.toast(t));
}

// ------------------------------------------------------------------ choosing messages
let picked = null; // { c, ids, bar }
export const picking = (c) => (picked?.c.id === c?.id ? picked : null);
export function select(c, m) {
  picked = { c, ids: new Set(m ? [m.id] : []) };
  u.again();
}
export function toggle(m) {
  picked.ids.has(m.id) ? picked.ids.delete(m.id) : picked.ids.add(m.id);
  u.again();
}
export function endPick() {
  if (picked) (picked = null), u.again();
}
export function pickBar() {
  const { c, ids } = picked, h = u.h, ms = c.msgs.filter((m) => ids.has(m.id)), n = ms.length, b = (i, t, f, off) => h('button.icon', { 'aria-label': t, title: t, disabled: !n || off, onclick: f }, u.icon(i, 24));
  const text = ms.filter((m) => m.t && !m.dl);
  return h('div.pickbar', {}, h('button.icon', { 'aria-label': 'Cancel', onclick: endPick }, u.icon('close', 24)), h('b', {}, n === 1 ? '1 selected' : `${n} selected`), b(ms.every((m) => m.st) && n ? 'star' : 'star_border', 'Star', () => (act(c, 'star', !ms.every((m) => m.st), { m: [...ids] }), endPick())), b('content_copy', 'Copy', () => (navigator.clipboard.writeText(text.map((m) => m.t).join('\n')).then(() => u.toast('Copied')), endPick()), !text.length), b('forward', 'Forward', () => (forward(ms), endPick()), ms.some((m) => !mayForward(m))), b('delete', 'Delete for me', () => dropThem(c, ms)));
}
async function dropThem(c, ms) {
  if (!(await u.ask(ms.length === 1 ? 'Delete this message for you?' : `Delete ${ms.length} messages for you?`, 'Here and on your phone. The others keep theirs.', 'Delete for me', true))) return;
  act(c, 'rm', true, { m: ms.map((m) => m.id) });
  endPick();
}
export const mayForward = (m) => !m.dl && !m.bad && !m.md?.once && !m.x && (!m.k || ([1, 2, 3, 9].includes(m.k) && (m.md?.id || m.md?.bs)));
export function forward(ms) {
  const h = u.h, on = new Set(), list = h('div.list', {}), go = h('button.btn', { disabled: true, onclick: () => {
    for (const id of on) for (const m of ms) {
      const { ed, gq, sp, votes, ...md } = m.md ?? {};
      core.send(st.chats.get(id), m.t.startsWith('↪ ') ? m.t.slice(m.t.indexOf('\n') + 1) : m.t, { ...md, fw: true });
    }
    d.close();
    u.toast(on.size === 1 ? `Sent to ${st.chats.get([...on][0]).name}` : `Sent to ${on.size} chats`);
  } }, 'Send');
  const l = all().filter((c) => !core.canWrite(c) && !core.closed(c)).sort((a, b) => (b.msgs.at(-1)?.at ?? 0) - (a.msgs.at(-1)?.at ?? 0));
  const draw = (q = '') => list.replaceChildren(...l.filter((c) => c.name.toLowerCase().includes(q)).slice(0, 100).map((c) => h('button.row', { 'aria-pressed': String(on.has(c.id)), onclick: () => (on.has(c.id) ? on.delete(c.id) : on.size < 5 ? on.add(c.id) : u.toast('5 chats at a time'), (go.disabled = !on.size), draw(q)) }, u.avatar(c), h('div', {}, h('b', {}, c.name)), u.icon(on.has(c.id) ? 'check_box' : 'check_box_outline_blank', 24, on.has(c.id) ? 'yes' : ''))));
  const d = u.dialog(h('h2', {}, 'Forward to'), h('label.find', {}, u.icon('search', 21), h('input', { type: 'search', placeholder: 'Search', 'aria-label': 'Search chats', oninput: (e) => draw(e.target.value.trim().toLowerCase()) })), list, h('div.do', {}, h('button.btn.soft', { onclick: () => d.close() }, 'Cancel'), go));
  draw();
}
export const starOne = (c, m) => act(c, 'star', !m.st, { m: [m.id] });
export const dropOne = (c, m) => dropThem(c, [m]);

// ------------------------------------------------------------------ settings
const KEYS = [['Ctrl K', 'Search chats'], ['Ctrl Alt N', 'New chat'], ['Ctrl Alt G', 'New group'], ['Ctrl Shift F', 'Search in this chat'], ['Ctrl Alt I', 'Contact or group info'], ['Ctrl Alt M', 'Mute this chat'], ['Alt ↑ and Alt ↓', 'The chat above, the chat below'], ['Shift Enter', 'New line'], ['Double click', 'Reply to a message'], ['Esc', 'Close']];
const PAGES = [['person', 'Profile', 'Name and about', profile], ['lock', 'Privacy', 'Last seen, photo, read receipts', privacy], ['palette', 'Look', 'Light or dark', looks], ['notifications', 'Notifications', 'Alerts on this computer', alerts], ...(desk ? [['computer', 'This computer', 'Start, lock, updates', null]] : []), ['keyboard', 'Keyboard shortcuts', 'Quick ways', keys], ['help', 'Help', 'Questions, terms, privacy', helps]];
let at = 0;
export function settingsList(show) {
  const h = u.h;
  return [...PAGES.map(([i, t, s, f], n) => h('button.it' + (n === at ? '.on' : ''), { 'aria-current': n === at ? 'true' : null, onclick: () => (f ? ((at = n), show()) : u.thisComputer()) }, u.icon(i, 23), h('span', {}, t, h('small', {}, s)))), h('button.it.bad', { onclick: u.logOut }, u.icon('logout', 23), h('span', {}, 'Log out'))];
}
export function settingsPage() {
  const box = u.h('div.inside', {});
  PAGES[at][3](box);
  return u.h('section.page', { 'aria-label': PAGES[at][1] }, u.h('header', {}, u.h('button.icon.back', { 'aria-label': 'Back', onclick: u.backToList }, u.icon('arrow_back')), u.h('b', {}, PAGES[at][1])), box);
}
async function profile(box) {
  const h = u.h, r = await tried(() => core.api('GET', '/v1/me'));
  if (!r?.user) return;
  const m = r.user, name = h('input.pin', { value: m.name ?? '', maxlength: 60, 'aria-label': 'Name' }), about = h('input.pin', { value: m.about ?? '', maxlength: 140, 'aria-label': 'About' }), go = h('button.btn', { disabled: true }, 'Save');
  const face = u.avatar({ id: m.id, peer: m.id, pv: m.photo_ver ?? 0, initials: (m.name || '?').slice(0, 1).toUpperCase(), color: 0 }, '.xl');
  name.oninput = about.oninput = () => (go.disabled = !name.value.trim() || (name.value.trim() === m.name && about.value.trim() === (m.about ?? '')));
  box.replaceChildren(h('div.who2', {}, face), h('form.card2', { onsubmit: async (e) => {
    e.preventDefault();
    go.disabled = true;
    if (await tried(() => core.saveMe({ name: name.value.trim(), about: about.value.trim() }))) (m.name = name.value.trim()), (m.about = about.value.trim()), u.toast('Saved');
    else go.disabled = false;
  } }, h('label', {}, 'Name', name), h('label', {}, 'About', about), h('div.do', {}, go)), h('div.card2', {}, h('p.pair', {}, 'Username', h('b', {}, m.username ? '@' + m.username : 'Not set')), h('p.pair', {}, 'Number', h('b', {}, m.phone ?? ''))), h('p.note', {}, 'Your photo, username, number and two-step PIN are changed on your phone.'));
}
async function privacy(box) {
  const h = u.h, r = await tried(() => core.api('GET', '/v1/me/privacy'));
  if (!r?.privacy) return;
  let v = r.privacy;
  const WHO = [['Everyone', 0], ['My contacts', 1], ['Nobody', 3]], name = (m) => (m === 2 ? 'My contacts, except some' : WHO.find((x) => x[1] === m)?.[0]);
  const draw = () => box.replaceChildren(h('div.card2', {}, [['lastSeen', 'Last seen'], ['photo', 'Profile photo'], ['about', 'About']].map(([k, t]) => line('visibility', t, async () => {
    const x = await pickOne(`Who can see my ${t.toLowerCase()}`, WHO, v[k].m);
    if (x && (await tried(async () => (v = await core.savePrivacy({ ...v, [k]: { ...v[k], m: x[0] } }))))) draw();
  }, { sub: name(v[k].m) })), line('person', 'Online', async () => {
    const x = await pickOne("Who can see when I'm online", [['Everyone', 0], ['Same as last seen', 1]], v.online);
    if (x && (await tried(async () => (v = await core.savePrivacy({ ...v, online: x[0] }))))) draw();
  }, { sub: v.online ? 'Same as last seen' : 'Everyone' }), h('label.it', {}, u.icon('done_all', 23), h('span', {}, 'Read receipts', h('small', {}, "Off: you don't see theirs either")), tall('Read receipts', st.rr, (e) => act(null, 'rr', e.target.checked)))), h('p.sec', {}, 'Blocked'), h('div.card2', {}, blocked.length ? blocked.map((c) => h('div.row', {}, u.avatar(c, '.s'), h('div', {}, h('b', {}, c.name)), h('button.link', { onclick: async () => (await tried(() => core.block(c, false)), privacy(box)) }, 'Unblock'))) : h('p.none', {}, 'You blocked nobody.')), h('p.note', {}, 'Exceptions for single people are set on your phone.'));
  const blocked = [...st.chats.values()].filter((c) => c.blk && !c.hide);
  draw();
}
function looks(box) {
  const h = u.h;
  box.replaceChildren(h('div.looks', {}, [['auto', 'Like the computer', 'brightness_auto'], ['light', 'Light', 'light_mode'], ['dark', 'Dark', 'dark_mode']].map(([k, t, i]) => h('button' + (look() === k ? '.on' : ''), { 'aria-pressed': String(look() === k), onclick: () => (setLook(k), looks(box)) }, h(`span.${k}`, {}, h('i'), h('i')), h('b', {}, u.icon(i, 20), t)))), h('p.note', {}, 'The colour of a single chat: open it, then the three dots, Chat theme.'));
}
function alerts(box) {
  const h = u.h, on = desk ? 'on' : calls.alerts();
  if (desk) {
    desk.settings().then((s) => box.replaceChildren(h('div.card2', {}, h('label.it', {}, u.icon('visibility_off', 23), h('span', {}, 'Hide names in alerts', h('small', {}, 'Good for a shared office')), tall('Hide names', s.hideNames, (e) => desk.set('hideNames', e.target.checked)))), h('p.note', {}, 'Mute a single chat with its three dots. What rings on your phone is set there.')));
    return;
  }
  box.replaceChildren(h('div.card2', {}, line('notifications', on === 'on' ? 'Alerts are on' : on === 'none' ? "This browser can't show alerts" : 'Turn on alerts', async () => (on === 'on' || on === 'none' || (await u.alertsOn(), alerts(box))), { sub: 'Calls and messages when BAATLY is behind other windows' }), on === 'on' && h('label.it', {}, u.icon('visibility_off', 23), h('span', {}, 'Hide names in alerts', h('small', {}, 'Good for a shared office')), tall('Hide names', calls.hidesNames(), (e) => calls.hideNames(e.target.checked)))), h('p.note', {}, 'Mute a single chat with its three dots. What rings on your phone is set there.'));
}
function keys(box) {
  box.replaceChildren(u.h('div.card2', {}, KEYS.map(([k, t]) => u.h('p.pair', {}, t, u.h('kbd', {}, k)))));
}
function helps(box) {
  box.replaceChildren(u.h('div.card2', {}, line('help', 'Common questions', u.help), line('description', 'Terms', () => open(`${API_SITE}/terms`, '_blank', 'noopener')), line('security', 'Privacy Policy', () => open(`${API_SITE}/privacy`, '_blank', 'noopener'))), u.h('p.note', {}, 'Something not working? On your phone: Settings, then Help.'));
}
