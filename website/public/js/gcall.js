import * as core from './core.js';
import * as K from './calls.js';

// Calls with up to four people, spoken the way the phone app speaks (lib/data/group_calls.dart): everyone
// is connected to everyone, whoever comes in calls those who are there, and the server only passes it on.
const { api, st } = core;
export const MOST = 4;
export const EMOJI = ['👍', '❤️', '😂', '😮', '👏', '🎉'];
const send = (s, what, body = {}) => api('POST', `/v1/gcalls/${s.id}/${what}`, body);
const signal = (s, to, kind, data) => send(s, 'signal', { to, kind, data }).catch(() => {});
const newId = () => 'grp-' + [...crypto.getRandomValues(new Uint8Array(12))].map((x) => x.toString(16).padStart(2, '0')).join('');
const here = (s) => K.current() === s && s.state !== 'ended';
const film = (s) => s.screen?.getVideoTracks()[0] ?? s.local?.getVideoTracks()[0] ?? null;
const fresh = (x) => K.fresh({ group: true, peers: new Map(), asked: new Map(), talk: new Set(), ...x });
const ask = (s, ids) => ids.forEach((id) => s.asked.set(id, Date.now()));
/** Whose phones still ring for this call. */
export const ringing = (s) => [...s.asked].filter(([id, at]) => !s.peers.has(id) && Date.now() - at < 45_000).map(([id]) => id);

// ------------------------------------------------------------------ in and out
export async function start(c, video, people) {
  const s = fresh({ id: newId(), gid: c.gid, name: c.name, out: true, video, state: 'calling' });
  await go(s, async () => {
    const d = await api('POST', '/v1/gcalls', { groupId: c.gid, callId: s.id, video, people });
    // One is going on in this group already: into that.
    if (d.existing) (s.id = d.callId), d.video || (s.video = false);
    else ask(s, people);
  });
}
/** A call between two becomes one with more: the other one's app comes along by itself. */
export async function grow(one, people) {
  const id = newId(), d = await api('POST', '/v1/gcalls/adhoc', { people: [one.peer, ...people], callId: id, video: one.video, upgrade: one.id, upgradePeer: one.peer });
  const s = K.swap(() => fresh({ id: d.callId, name: [one.peer, ...people].map((x) => core.nameOf(x).split(' ')[0]).join(', '), out: true, video: one.video, state: 'connecting', muted: one.muted }));
  ask(s, people);
  await go(s);
}
export async function add(s, people) {
  ask(s, (await send(s, 'add', { people })).people);
  K.draw();
}
async function go(s, before) {
  K.build();
  K.draw();
  K.aside();
  try {
    await K.hear(s);
  } catch (e) {
    K.say(K.noMic(e));
    return K.over(s, 'Not started');
  }
  if (!here(s)) return K.quiet(s);
  try {
    await before?.();
    if (here(s)) await join(s);
  } catch (e) {
    if (!here(s)) return;
    K.say(e instanceof core.ApiError ? e.message : "Couldn't start the call.");
    K.over(s, "Couldn't start the call");
  }
}
export async function join(s) {
  if (s.muted) s.local.getAudioTracks().forEach((t) => (t.enabled = false));
  if (!s.video) s.local.getVideoTracks().forEach((t) => (t.stop(), s.local.removeTrack(t)));
  const { people } = await send(s, 'join', { alive: true });
  if (!here(s)) return void send(s, 'leave').catch(() => {});
  s.placed = true;
  s.beat = setInterval(() => alive(s), 25_000);
  if (people.length) live(s);
  else {
    s.state = 'ringing';
    K.tone('back');
    s.timer = setTimeout(() => s.peers.size || K.hangUp('No answer'), 50_000);
  }
  people.forEach((id) => offer(s, id).catch(() => {}));
  K.draw();
}
function live(s) {
  clearTimeout(s.timer);
  K.tone();
  s.state = 'connected';
  if (s.since) return;
  s.since = Date.now();
  s.ears = setInterval(() => listen(s), 700);
}
/** Ends what `over` in calls.js doesn't know about. */
export function close(s) {
  clearInterval(s.beat);
  clearInterval(s.ears);
  for (const p of s.peers.values()) p.pc?.close(), p.sound.remove();
}
export const leave = (s) => s.placed && send(s, 'leave').catch(() => {});
export const no = (s) => send(s, 'decline').catch(() => {});

/** I am still here; and who else is? */
export async function alive(s) {
  if (!here(s) || !s.placed) return;
  const d = await send(s, 'alive').catch(() => null);
  if (!here(s)) return;
  if (d?.ended) return K.over(s, 'Call ended');
  if (d) {
    const now = new Set(d.people);
    for (const [id, p] of s.peers) {
      const gone = !p.on && !now.has(id);
      if (gone && p.missing) drop(s, id);
      p.missing = gone;
    }
  }
  // Lost on the way: one of the two connects again, so offers never meet.
  for (const [id, p] of s.peers) if (!p.on && st.me.id < id && Date.now() - p.tried > 12_000) offer(s, id).catch(() => {});
}

// ------------------------------------------------------------------ one of the others
function person(s, id) {
  let p = s.peers.get(id);
  if (!p) {
    p = { id, stream: new MediaStream(), sound: K.sound(), is: {}, tried: Date.now() };
    s.peers.set(id, p);
  }
  s.asked.delete(id);
  return p;
}
async function connect(s, id) {
  const p = person(s, id), old = p.pc, pc = (p.pc = new RTCPeerConnection({ iceServers: await K.routes() }));
  p.tried = Date.now();
  p.on = false;
  old?.close();
  p.stream.getTracks().forEach((t) => p.stream.removeTrack(t));
  pc.ontrack = ({ track: t }) => {
    p.stream.getTracks().filter((x) => x.kind === t.kind).forEach((x) => p.stream.removeTrack(x));
    p.stream.addTrack(t);
    if (t.kind === 'audio') (p.sound.srcObject = new MediaStream([t])), p.sound.play().catch(() => {});
    K.draw();
  };
  pc.onconnectionstatechange = () => {
    if (p.pc !== pc || !here(s)) return;
    p.on = pc.connectionState === 'connected';
    if (p.on) live(s), (p.missing = false), tellState(s, id), slim(p);
    else if (pc.connectionState === 'failed') alive(s);
    K.draw();
  };
  return p;
}
/** Everyone sends to everyone: not more than a home connection can take. */
function slim(p) {
  const x = p.vs?.getParameters();
  if (!x?.encodings?.length) return;
  x.encodings[0].maxBitrate = 700_000;
  p.vs.setParameters(x).catch(() => {});
}
async function offer(s, id) {
  const { pc, ...p } = await connect(s, id);
  s.local.getAudioTracks().forEach((t) => pc.addTrack(t, s.local));
  if (s.video) s.peers.get(id).vs = pc.addTransceiver(film(s) ?? 'video', { direction: 'sendrecv', streams: [s.local] }).sender;
  await pc.setLocalDescription(await pc.createOffer());
  const d = await K.gathered(pc);
  if (here(s) && s.peers.get(p.id)?.pc === pc) await signal(s, id, 'offer', JSON.stringify(d));
}
async function answer(s, id, d) {
  const p = await connect(s, id), pc = p.pc;
  await pc.setRemoteDescription(d);
  s.local.getAudioTracks().forEach((t) => pc.addTrack(t, s.local));
  const v = pc.getTransceivers().find((t) => t.receiver.track.kind === 'video');
  if (v) {
    v.direction = 'sendrecv';
    v.sender.setStreams?.(s.local);
    await v.sender.replaceTrack(film(s));
    p.vs = v.sender;
  }
  await pc.setLocalDescription(await pc.createAnswer());
  await signal(s, id, 'answer', JSON.stringify(await K.gathered(pc)));
}
function drop(s, id) {
  const p = s.peers.get(id);
  if (!p) return;
  p.pc?.close();
  p.sound.remove();
  s.peers.delete(id);
  s.talk.delete(id);
  if (!s.peers.size && s.since) return K.hangUp('Everyone left');
  K.draw();
}

// ------------------------------------------------------------------ what I show
export const tellState = (s, to) => (to ? [to] : [...s.peers.keys()]).forEach((id) => signal(s, id, 'state', JSON.stringify({ m: !!s.muted, c: !film(s), ...(s.screen ? { s: 1 } : {}) })));
/** Another picture for everyone: the camera, the screen, or none. */
export async function show(s) {
  await Promise.all([...s.peers.values()].map((p) => p.vs?.replaceTrack(film(s)).catch(() => {})));
  tellState(s);
}
export function react(s, e) {
  for (const p of s.peers.values()) if (p.on) signal(s, p.id, 'react', e);
}
async function listen(s) {
  const now = new Set();
  await Promise.all([...s.peers.values()].map(async (p) => {
    if (!p.on) return;
    for (const r of (await p.pc.getStats().catch(() => new Map())).values()) {
      if (!((r.audioLevel ?? 0) > 0.02)) continue;
      if (r.type === 'inbound-rtp' && r.kind === 'audio') now.add(p.id);
      if (r.type === 'media-source' && !s.muted) now.add('me');
    }
  }));
  if (!here(s) || (now.size === s.talk.size && [...now].every((x) => s.talk.has(x)))) return;
  s.talk = now;
  K.draw();
}

// ------------------------------------------------------------------ what the server says
export async function onEvent(ev) {
  const { action, callId, from } = ev, s = K.current();
  if (action === 'ring') {
    if (ev.upgrade) {
      // Who I talk to brought in someone else. Not on this device: it goes on where I am.
      if (s?.id !== ev.upgrade || s.group) return;
      const next = K.swap(() => fresh({ id: callId, name: `${s.name} and others`, video: s.video, state: 'connecting', muted: s.muted }));
      return go(next);
    }
    if (s && s.state !== 'ended') return;
    if (s) K.clear();
    const c = core.chatOfGroup(ev.groupId), who = core.nameOf(from);
    return K.ringNow(fresh({ id: callId, gid: c?.gid, name: c?.name ?? `${who === 'Someone' ? ev.name || who : who} and others`, secret: !!c?.hide, video: ev.video === true, why: `${who === 'Someone' ? ev.name || who : who} is calling`, state: 'incoming' }));
  }
  if (!s?.group || s.id !== callId || s.state === 'ended') return;
  switch (action) {
    case 'taken':
      if (s.state === 'incoming' || ev.how === 'answer') K.over(s, `${ev.how === 'answer' ? 'Answered' : 'Declined'} on your ${ev.by === 'web' ? 'other computer' : 'phone'}`);
      break;
    case 'joined':
      if (s.state === 'incoming') return;
      person(s, from);
      K.draw();
      break;
    case 'offer':
      if (s.placed) await answer(s, from, JSON.parse(ev.data));
      break;
    case 'answer':
      await s.peers.get(from)?.pc?.setRemoteDescription(JSON.parse(ev.data));
      break;
    case 'hold':
    case 'state': {
      const p = s.peers.get(from);
      if (!p) return;
      if (action === 'hold') p.held = ev.data === 'on';
      else p.is = JSON.parse(ev.data);
      K.draw();
      break;
    }
    case 'react':
      if (s.peers.has(from)) K.fly(String(ev.data ?? '').slice(0, 16), from);
      break;
    case 'declined':
      s.asked.delete(from);
      if (!s.peers.size && !s.asked.size && s.state === 'ringing') return K.hangUp('Declined');
      K.draw();
      break;
    case 'left':
      drop(s, from);
      break;
    case 'ended':
      K.over(s, s.state === 'incoming' ? 'Missed call' : 'Call ended', s.state === 'incoming');
  }
}

// ------------------------------------------------------------------ the tiles
export function tiles(s, box, ui) {
  const { h, icon } = ui, want = [...s.peers.keys(), ...ringing(s), 'me'].slice(-MOST), have = (s.tiles ??= new Map());
  for (const [id, t] of have) if (!want.includes(id)) t.e.remove(), have.delete(id);
  want.forEach((id, i) => {
    const me = id === 'me', p = s.peers.get(id);
    let t = have.get(id);
    if (!t) {
      const c = me ? null : core.chatOf(id), v = h('video', { autoplay: true, playsinline: true });
      v.muted = true;
      v.disablePictureInPicture = true;
      const name = me ? 'You' : core.nameOf(id);
      t = { v, name: h('span', {}, name), mic: icon('mic_off', 16) };
      t.e = h('div.seat', { 'data-who': id }, v, ui.avatar(c ?? { id, initials: (me ? st.me.name || 'You' : name).slice(0, 1).toUpperCase(), color: 2 }), h('p', {}, t.name, t.mic), h('i.flies', {}));
      have.set(id, t);
    }
    const mine = me ? film(s) : p?.on && !p.held && !p.is.c ? p.stream.getVideoTracks()[0] : null;
    if (t.track !== mine) (t.track = mine), (t.v.srcObject = mine ? new MediaStream([mine]) : null), mine && t.v.play().catch(() => {});
    t.v.hidden = !mine;
    t.v.classList.toggle('mirror', me && !s.screen);
    t.v.classList.toggle('whole', me ? !!s.screen : !!p?.is.s);
    t.mic.style.display = (me ? s.muted : p?.is.m) ? '' : 'none';
    t.e.classList.toggle('talk', s.talk.has(id));
    const n = me ? 'You' : core.nameOf(id), say = me ? n : !p ? `${n}, ringing…` : p.held ? `${n}, on hold` : p.on ? n : `${n}, connecting…`;
    if (t.name.textContent !== say) t.name.textContent = say;
    if (box.children[i] !== t.e) box.insertBefore(t.e, box.children[i] ?? null);
  });
  box.dataset.n = want.length;
}

/** A list to choose people from: `ids`, at most `most`. `done` gets them. */
export function chooser(ui, { ids, most, ok, on = [], done, close: shut }) {
  const { h, icon } = ui, picked = new Set(on), list = h('div.list', {}), count = h('small', {}), go = h('button.btn', { onclick: async () => {
    go.disabled = true;
    await done([...picked]);
    go.disabled = !picked.size;
  } }, ok);
  const all = ids.map((id) => [id, core.nameOf(id)]).sort((a, b) => a[1].localeCompare(b[1]));
  const draw = (q = '') => {
    count.textContent = `${picked.size} of ${most}`;
    go.disabled = !picked.size;
    const l = all.filter(([, n]) => n.toLowerCase().includes(q)).slice(0, 200);
    list.replaceChildren(...(l.length ? l.map(([id, n]) => h('button.row', { 'aria-pressed': String(picked.has(id)), onclick: () => {
      picked.has(id) ? picked.delete(id) : picked.size < most && picked.add(id);
      draw(q);
    } }, ui.avatar(core.chatOf(id) ?? { id, color: [...id].reduce((a, x) => a + x.charCodeAt(0), 0) % 7, initials: n.slice(0, 1).toUpperCase() }), h('div', {}, h('b', {}, n), core.chatOf(id)?.presence && h('p.last', {}, h('span', {}, core.chatOf(id).presence))), icon(picked.has(id) ? 'check_box' : 'check_box_outline_blank', 24, picked.has(id) ? 'yes' : ''))) : [h('p.none', {}, 'Nobody found')]));
  };
  draw();
  return { count, go, parts: [all.length > 6 && h('label.find', {}, icon('search', 21), h('input', { type: 'search', placeholder: 'Search name', 'aria-label': 'Search name', oninput: (e) => draw(e.target.value.trim().toLowerCase()) })), list, h('div.do', {}, shut && h('button.btn.soft', { onclick: shut }, 'Cancel'), go)] };
}
