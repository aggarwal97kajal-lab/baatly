import * as core from './core.js';

// Voice and video calls with one person, spoken the way the phone app speaks (lib/data/calls.dart):
// one offer with all its routes, an answer at once with its routes after it, and numbered offers later on.
const { api, st } = core;
let ui; // h, icon, avatar, toast, render, open: from ui.js
let cur = null;
export const current = () => cur;
/** The desktop app: small windows and alerts of its own (desktop/preload.js). */
const desk = window.baatly;
const BUSY = 'You are already on a call';

// ------------------------------------------------------------------ the server
let ice = null, iceAt = 0;
async function routes() {
  if (ice && Date.now() - iceAt < 3600_000) return ice;
  try {
    ice = (await api('GET', '/v1/calls/ice')).iceServers;
    iceAt = Date.now();
    return ice;
  } catch {
    return [{ urls: ['stun:stun.l.google.com:19302'] }];
  }
}
const signal = (s, action, data) => api('POST', `/v1/calls/${s.id}/signal`, { action, ...(data === undefined ? {} : { data }) });
const tell = (s, action, data) => signal(s, action, data).catch(() => {});

// ------------------------------------------------------------------ sound and picture
const devices = () => navigator.mediaDevices;
const CAMERA = { width: { ideal: 1280 }, height: { ideal: 720 }, facingMode: 'user' };
const noMic = (e) => (e?.name === 'NotAllowedError' ? 'Allow the microphone for this page, then try again.' : e?.name === 'NotFoundError' ? 'No microphone found on this computer.' : "Couldn't use the microphone. Is another app using it?");
async function hear(s) {
  if (s.video) {
    try {
      return (s.local = await devices().getUserMedia({ audio: true, video: CAMERA }));
    } catch {
      s.noCam = true; // busy, refused or none: with sound only
    }
  }
  return (s.local = await devices().getUserMedia({ audio: true }));
}
const camOf = (s) => s.local?.getVideoTracks()[0] ?? null;

async function connect(s) {
  const pc = (s.pc = new RTCPeerConnection({ iceServers: await routes() }));
  for (const t of s.local.getTracks()) {
    const sender = pc.addTrack(t, s.local);
    if (t.kind === 'video') s.vs = sender;
  }
  pc.ontrack = ({ track }) => {
    const to = track.kind === 'audio' ? s.far : s.seen;
    to.getTracks().forEach((t) => to.removeTrack(t));
    to.addTrack(track);
    if (track.kind === 'video') s.remoteVideo = true;
    draw();
    play();
  };
  pc.onconnectionstatechange = () => {
    if (cur !== s) return;
    const now = pc.connectionState;
    if (now === 'connected') {
      if (s.state !== 'connected') (s.state = 'connected'), (s.since = Date.now());
      else if (s.lost) (s.lost = 0), clearInterval(s.mend), tell(s, 'hold', 'off');
      draw();
      ui.render();
    } else if (s.state === 'connected' && (now === 'failed' || now === 'disconnected')) broken(s);
    else if (now === 'failed') hangUp("Couldn't connect");
  };
}

/** Another Wi-Fi, a tunnel: look for a new way there. Only the caller asks, so both never do at once. */
function broken(s) {
  if (s.lost) return;
  s.lost = Date.now();
  draw();
  let turn = 0;
  s.mend = setInterval(() => {
    if (cur !== s || !s.lost) return clearInterval(s.mend);
    if (Date.now() - s.lost > 40_000) return hangUp('Connection lost');
    if (s.out && turn++ % 3 === 0) s.pc.restartIce(), offerAgain(s).catch(() => {});
  }, 2000);
}

/** The whole of what we offer in one piece: a relay route is enough, a direct one gets a second more. */
async function gathered(pc) {
  await new Promise((ok) => {
    const most = setTimeout(ok, 3000);
    let soon;
    const done = () => (clearTimeout(most), clearTimeout(soon), ok());
    if (pc.iceGatheringState === 'complete') return done();
    pc.onicegatheringstatechange = () => pc.iceGatheringState === 'complete' && done();
    pc.onicecandidate = ({ candidate: c }) => {
      const relay = c?.type === 'relay';
      if (!c || (!relay && (soon || c.type !== 'srflx'))) return;
      clearTimeout(soon);
      soon = setTimeout(done, relay ? 150 : 1000);
    };
  });
  pc.onicecandidate = null;
  return { sdp: pc.localDescription.sdp, type: pc.localDescription.type };
}
async function offerAgain(s) {
  const n = (s.no = (s.no ?? 0) + 1);
  await s.pc.setLocalDescription(await s.pc.createOffer());
  const d = await gathered(s.pc);
  if (cur === s && n === s.no) await tell(s, 'reoffer', JSON.stringify({ ...d, n }));
}

// ------------------------------------------------------------------ calling
const fresh = (x) => (desk?.inCall(true), cur = { far: new MediaStream(), seen: new MediaStream(), early: [], at: Date.now(), ...x });

export async function start(c, video) {
  if (cur) return ui.toast(BUSY);
  if (!st.online) return ui.toast("You're offline. Check your internet.");
  const s = fresh({ id: [...crypto.getRandomValues(new Uint8Array(12))].map((x) => x.toString(16).padStart(2, '0')).join(''), peer: c.peer, name: c.name, out: true, video, state: 'calling' });
  build();
  draw();
  try {
    await hear(s);
  } catch (e) {
    ui.toast(noMic(e));
    return over(s, 'Not started');
  }
  if (cur !== s) return quiet(s);
  try {
    draw();
    await connect(s);
    await s.pc.setLocalDescription(await s.pc.createOffer());
    const offer = JSON.stringify(await gathered(s.pc));
    if (cur !== s) return;
    await api('POST', '/v1/calls', { to: s.peer, callId: s.id, video, offer });
    s.placed = true;
    if (cur !== s) return void tell(s, 'end'); // hung up while it was on its way
    if (s.state === 'calling') tone('back');
    s.timer = setTimeout(() => (s.state === 'calling' || s.state === 'ringing') && hangUp('No answer'), 45_000);
  } catch (e) {
    if (cur !== s) return;
    ui.toast(e instanceof core.ApiError ? e.message : "Couldn't start the call.");
    over(s, "Couldn't call");
  }
}

function incoming(x) {
  const c = core.chatOf(x.from);
  const s = fresh({ id: x.id, peer: x.from, name: core.nameOf(x.from), secret: !!c?.hide, out: false, video: x.video, offer: x.offer, state: 'incoming' });
  try {
    s.share = JSON.parse(x.offer).share === true;
  } catch {}
  tell(s, 'ringing');
  build();
  draw();
  tone('ring');
  s.timer = setTimeout(() => s.state === 'incoming' && over(s, 'Missed call', true), 50_000);
  // Their name may not be here yet, and why they call is still closed.
  Promise.all([s.name === 'Someone' ? core.chatWith(s.peer).then((c) => (s.name = c.name)).catch(() => {}) : null, x.note ? core.whyCall(s.peer, x.note).then((w) => (s.why = w)) : null]).then(() => {
    if (cur !== s || s.state !== 'incoming') return;
    draw();
    if (!core.inView()) desk ? pop() : alertNow(s);
  });
}

export async function accept() {
  const s = cur;
  if (s?.state !== 'incoming') return;
  s.state = 'connecting';
  tone();
  unalert();
  draw();
  try {
    await hear(s);
  } catch (e) {
    ui.toast(noMic(e));
    if (cur !== s) return;
    s.state = 'incoming'; // still ringing, here and on the phone
    return draw();
  }
  if (cur !== s) return quiet(s);
  clearTimeout(s.timer);
  try {
    const { sdp, type } = JSON.parse(s.offer);
    await connect(s);
    await s.pc.setRemoteDescription({ sdp, type });
    const mine = await s.pc.createAnswer();
    const wayOut = [];
    let said = false;
    const way = (c) => tell(s, 'ice', JSON.stringify({ candidate: c.candidate, sdpMid: c.sdpMid, sdpMLineIndex: c.sdpMLineIndex }));
    s.pc.onicecandidate = ({ candidate: c }) => c?.candidate && (said ? way(c) : wayOut.push(c));
    await s.pc.setLocalDescription(mine);
    await signal(s, 'answer', JSON.stringify({ sdp: mine.sdp, type: mine.type }));
    said = true;
    wayOut.forEach(way);
    draw();
    s.timer = setTimeout(() => cur === s && s.state === 'connecting' && hangUp("Couldn't connect"), 30_000);
  } catch (e) {
    if (cur !== s) return;
    if (e.status === 409) return over(s, e.code === 'TAKEN' ? 'Answered on your other device' : 'Call ended');
    hangUp("Couldn't connect");
  }
}
export function decline() {
  const s = cur;
  if (s?.state !== 'incoming') return;
  tell(s, 'reject');
  over(s, 'Declined');
}

export function hangUp(why = 'Call ended') {
  const s = cur;
  if (!s || s.state === 'ended') return;
  if (s.state === 'incoming') return decline();
  if (!s.out || s.placed) tell(s, 'end');
  over(s, why);
}
function quiet(s) {
  for (const m of [s.local, s.screen]) m?.getTracks().forEach((t) => ((t.onended = null), t.stop()));
}
/** Nothing of it goes on, and nobody has to be told. */
function over(s, why, missed) {
  if (cur !== s || s.state === 'ended') return;
  s.state = 'ended';
  s.end = why;
  clearTimeout(s.timer);
  clearInterval(s.mend);
  tone();
  unalert();
  quiet(s);
  s.pc?.close();
  if (missed) alertNow(s, true);
  draw();
  ui.render();
  setTimeout(() => {
    if (cur !== s) return;
    cur = null;
    clear();
    ui.render();
  }, 1300);
  setTimeout(core.syncCalls, 900);
  desk?.inCall(false);
}
/** Logged out, or BAATLY goes on in another window. */
export function drop() {
  const s = cur;
  if (!s) return;
  if (s.state !== 'incoming') tell(s, 'end');
  over(s, 'Call ended');
  cur = null;
  clear();
}

// ------------------------------------------------------------------ what the server says
async function onEvent(ev) {
  const { action, callId } = ev, s = cur;
  if (action === 'offer') {
    if (s?.id === callId) return;
    if (s && s.state !== 'ended') return void api('POST', `/v1/calls/${callId}/signal`, { action: 'busy' }).catch(() => {});
    if (s) (cur = null), clear();
    return incoming({ id: callId, from: ev.from, video: ev.video === true, offer: ev.offer, note: ev.note });
  }
  if (!s || s.id !== callId || s.state === 'ended') {
    if (['over', 'end', 'reject', 'busy'].includes(action)) setTimeout(core.syncCalls, 1500);
    return;
  }
  const data = () => JSON.parse(ev.data);
  switch (action) {
    case 'taken':
      if (s.state === 'incoming' || s.state === 'connecting') over(s, `${ev.how === 'answer' ? 'Answered' : 'Declined'} on your ${ev.by === 'web' ? 'other computer' : 'phone'}`);
      break;
    case 'over':
      if (s.state === 'incoming') over(s, 'Missed call', true);
      break;
    case 'ringing':
      if (s.state === 'calling') (s.state = 'ringing'), draw();
      break;
    case 'answer': {
      if (!s.out || s.answered) return;
      s.answered = true;
      tone();
      clearTimeout(s.timer);
      s.state = 'connecting';
      draw();
      const { sdp, type } = data();
      await s.pc.setRemoteDescription({ sdp, type });
      s.ready = true;
      s.early.splice(0).forEach((c) => s.pc.addIceCandidate(c).catch(() => {}));
      break;
    }
    case 'ice': {
      const c = data();
      if (s.ready || !s.out) s.pc?.addIceCandidate(c).catch(() => {});
      else s.early.push(c);
      break;
    }
    case 'reoffer': {
      const { sdp, type, n } = data();
      await s.pc.setRemoteDescription({ sdp, type });
      await s.pc.setLocalDescription(await s.pc.createAnswer());
      await tell(s, 'reanswer', JSON.stringify({ ...(await gathered(s.pc)), ...(n === undefined ? {} : { n }) }));
      break;
    }
    case 'reanswer': {
      const { sdp, type, n } = data();
      if (n === undefined || n === s.no) await s.pc.setRemoteDescription({ sdp, type });
      break;
    }
    case 'cam':
      s.remoteVideo = ev.data !== 'off';
      s.remoteScreen = ev.data === 'screen';
      draw();
      play();
      break;
    case 'hold':
      s.held = ev.data === 'on';
      draw();
      break;
    case 'reject':
      over(s, { later: 'Will call you later', reply: 'Is writing to you', sched: 'Is choosing a time to call you back' }[ev.data] ?? 'Declined');
      break;
    case 'busy':
      over(s, 'On another call');
      break;
    case 'end':
      over(s, s.state === 'incoming' ? 'Missed call' : 'Call ended', s.state === 'incoming');
  }
}
/** The connection is back: what did I miss? */
async function onBack() {
  try {
    const s = cur;
    if (s && s.state !== 'ended') {
      if (s.out && !s.placed) return;
      const { status } = (await api('GET', `/v1/calls/${s.id}`)).call;
      if (cur === s && !['ringing', 'answered'].includes(status)) over(s, 'Call ended', s.state === 'incoming' && status === 'missed');
    } else {
      const { call: x } = await api('GET', '/v1/calls/ringing');
      if (x && !cur) incoming({ ...x, from: x.caller });
    }
  } catch {}
  core.syncCalls();
}

// ------------------------------------------------------------------ buttons
function mute() {
  cur.muted = !cur.muted;
  cur.local?.getAudioTracks().forEach((t) => (t.enabled = !cur.muted));
  draw();
}
/** A picture of mine into the call: over the one that is there, or as something new they must agree to. */
async function put(s, track) {
  if (s.vs) return s.vs.replaceTrack(track);
  if (!track) return;
  s.vs = s.pc.addTrack(track, s.local);
  await offerAgain(s);
}
async function camera() {
  const s = cur, t = camOf(s);
  if (!['connected', 'ringing', 'calling'].includes(s.state) || !s.pc || s.busy) return;
  s.busy = true;
  try {
    if (t) {
      t.stop(); // the light on the laptop goes off too
      s.local.removeTrack(t);
      if (!s.screen) await put(s, null), tell(s, 'cam', 'off');
    } else {
      if (s.state !== 'connected') return ui.toast('You can turn the camera on when they answer.');
      const cam = (await devices().getUserMedia({ video: CAMERA })).getVideoTracks()[0];
      if (cur !== s || s.state === 'ended') return cam.stop();
      s.local.addTrack(cam);
      s.video = true;
      if (!s.screen) await put(s, cam), tell(s, 'cam', 'on');
    }
  } catch (e) {
    ui.toast(e?.name === 'NotAllowedError' ? 'Allow the camera for this page, then try again.' : "Couldn't use the camera.");
  } finally {
    s.busy = false;
    draw();
    play();
  }
}
async function share() {
  const s = cur;
  if (s.screen) return unshare(s);
  if (s.state !== 'connected' || s.busy) return;
  s.busy = true;
  try {
    const m = await (pip ?? window).navigator.mediaDevices.getDisplayMedia({ video: true });
    if (cur !== s || s.state === 'ended') return m.getTracks().forEach((t) => t.stop());
    s.screen = m;
    const t = m.getVideoTracks()[0];
    t.onended = () => unshare(s);
    await put(s, t);
    tell(s, 'cam', 'screen');
  } catch (e) {
    if (e?.name !== 'NotAllowedError') ui.toast("Couldn't share the screen.");
  } finally {
    s.busy = false;
    draw();
  }
}
async function unshare(s) {
  if (!s.screen) return;
  s.screen.getTracks().forEach((t) => ((t.onended = null), t.stop()));
  s.screen = null;
  if (cur !== s || s.state === 'ended') return;
  await put(s, camOf(s)).catch(() => {});
  tell(s, 'cam', camOf(s) ? 'on' : 'off');
  draw();
}

// ------------------------------------------------------------------ what is on screen
let root = null, el = {}, look = null, pip = null, ticking;
const clockOf = (s) => {
  const n = Math.max(0, Math.floor((Date.now() - s.since) / 1000)), p = (x) => String(x).padStart(2, '0');
  return n >= 3600 ? `${Math.floor(n / 3600)}:${p(Math.floor(n / 60) % 60)}:${p(n % 60)}` : `${Math.floor(n / 60)}:${p(n % 60)}`;
};
const kind = (s) => (s.share ? 'Wants to show you their screen' : `Incoming ${s.video ? 'video' : 'voice'} call`);
const state = (s) =>
  ({ calling: 'Calling…', ringing: 'Ringing…', incoming: kind(s), connecting: 'Connecting…', ended: s.end })[s.state] ??
  (s.lost ? 'Reconnecting…' : s.held ? 'On hold' : `${s.muted ? 'You are muted, ' : ''}${clockOf(s)}`);
export const inCall = (id) => cur && cur.peer === id && !['incoming', 'ended'].includes(cur.state) && (cur.state === 'connected' ? 'In call' : 'Calling');
export const callName = () => (cur?.video ? 'Video call' : 'Voice call');

function build() {
  clear();
  const { h, icon } = ui, s = cur;
  const b = (name, i, f, cls = '') => (el[name] = h('button.cb' + cls, { onclick: f }, icon(i, 23)));
  el = {};
  el.far = h('video', { autoplay: true, playsinline: true });
  el.near = h('video.near', { autoplay: true, playsinline: true });
  el.far.className = 'far';
  el.far.muted = el.near.muted = true;
  el.near.disablePictureInPicture = el.far.disablePictureInPicture = true;
  el.sound = h('audio', { autoplay: true }); // stays in the page, whatever window the rest is in
  el.name = h('b', {}, s.name);
  el.state = h('small', { role: 'timer' });
  el.why = h('p.why', { hidden: true });
  el.big = h('button.icon', { onclick: () => ((look = root.dataset.look === 'big' ? 'small' : 'big'), draw()) });
  el.pop = h('button.icon', { 'aria-label': 'Keep on top of other windows', title: 'Keep on top of other windows', onclick: () => (pip ? pip.close() : pop()) }, icon('picture_in_picture_alt', 21));
  el.face = undefined;
  el.av = h('i');
  el.top = h('div.ctop', {}, el.av, h('div', {}, el.name, el.state), el.big, el.pop);
  const word = (name, i, t, f, cls) => (el[name] = h('button.cw' + cls, { onclick: f }, icon(i, 22), t));
  el.ask = h('div.cdo.ask', {}, word('no', 'call_end', 'Decline', decline, '.bad'), word('yes', s.video ? 'videocam' : 'call', 'Accept', accept, '.ok'));
  el.run = h('div.cdo', {}, b('mic', 'mic', mute), b('cam', 'videocam', camera), h('i.gap'), b('scr', 'screen_share', share), b('msg', 'chat', () => (pip && window.focus(), (look = 'small'), draw(), ui.open(s.peer))), b('end', 'call_end', () => hangUp(), '.bad'));
  el.msg.setAttribute('aria-label', (el.msg.title = 'Message'));
  el.end.setAttribute('aria-label', (el.end.title = 'End call'));
  root = h('section.call', { role: 'dialog', 'aria-label': `Call with ${s.name}` }, el.far, el.near, el.top, el.why, el.ask, el.run);
  drag(root);
  document.body.append(root, el.sound);
  clearInterval(ticking);
  ticking = setInterval(() => cur?.state === 'connected' && (el.state.textContent = state(cur)), 1000);
}
function clear() {
  clearInterval(ticking);
  pip?.close();
  pip = null;
  root?.remove();
  el.sound?.remove();
  root = null;
  look = null;
}
export function draw() {
  const s = cur;
  if (!s || !root) return;
  const { icon } = ui, cam = camOf(s), theirs = s.remoteVideo && s.state === 'connected';
  root.dataset.state = s.state;
  root.dataset.look = pip ? 'pip' : s.state === 'incoming' ? 'ask' : s.state === 'ended' && !s.since ? 'small' : look ?? (s.video || theirs ? 'big' : 'small');
  root.classList.toggle('pic', theirs || (!!cam && !theirs && s.state !== 'incoming'));
  const c = s.secret ? null : core.chatOf(s.peer), face = c ? core.face(c.peer, c.pv) : null;
  if (el.face !== `${face}${s.name}`) (el.face = `${face}${s.name}`), el.av.replaceWith((el.av = ui.avatar(s.secret ? { initials: '•' } : c ?? { id: s.peer, initials: s.name.slice(0, 1).toUpperCase() })));
  el.name.textContent = s.secret ? 'Locked chat' : s.name;
  el.state.textContent = state(s);
  el.why.hidden = !(s.why && s.state === 'incoming');
  el.why.textContent = s.why ?? '';
  el.ask.hidden = s.state !== 'incoming';
  el.run.hidden = s.state === 'incoming' || s.state === 'ended';
  el.big.hidden = !!pip || ['incoming', 'ended'].includes(s.state);
  if (pip && desk) desk.callSize(s.state === 'incoming' ? (s.why ? 200 : 168) : root.classList.contains('pic') ? 340 : 168);
  el.pop.hidden = !(desk || window.documentPictureInPicture) || ['incoming', 'ended'].includes(s.state);
  const small = root.dataset.look !== 'big', say = (b, i, t, on) => {
    if (b.dataset.i !== i) (b.dataset.i = i), b.replaceChildren(icon(i, b.classList.contains('icon') ? 21 : 23));
    b.setAttribute('aria-label', t);
    b.title = t;
    if (on !== undefined) b.classList.toggle('on', on);
  };
  say(el.big, small ? 'open_in_full' : 'close_fullscreen', small ? 'Make it bigger' : 'Make it smaller');
  say(el.mic, s.muted ? 'mic_off' : 'mic', s.muted ? 'Unmute' : 'Mute', !!s.muted);
  say(el.cam, cam ? 'videocam' : 'videocam_off', cam ? 'Turn camera off' : 'Turn camera on', false);
  say(el.scr, s.screen ? 'stop_screen_share' : 'screen_share', s.screen ? 'Stop sharing' : 'Share screen', !!s.screen);
  el.scr.hidden = !devices()?.getDisplayMedia;
  el.scr.disabled = s.state !== 'connected';
  // Theirs fills the window; until it is there, mine does.
  const mine = cam ? s.mineNow === cam ? el.keep : ((s.mineNow = cam), (el.keep = new MediaStream([cam]))) : null;
  const set = (v, m) => v.srcObject !== m && (v.srcObject = m);
  set(el.far, theirs ? s.seen : mine);
  el.far.classList.toggle('whole', !!(theirs && s.remoteScreen));
  el.far.classList.toggle('mirror', !theirs);
  el.far.hidden = !(theirs || mine);
  set(el.near, theirs ? mine : null);
  el.near.hidden = !(theirs && mine);
  set(el.sound, s.far);
}
/** A video that moves to another window stops; and a new one may need a push. */
function play() {
  for (const v of [el.far, el.near, el.sound]) if (v?.srcObject) v.play().catch(() => {});
}
/** The small window that stays above all others. The browser allows it on a click only. */
async function pop() {
  if (pip || !(desk || window.documentPictureInPicture) || !root) return;
  try {
    const pic = root.classList.contains('pic');
    const w = desk ? window.open('', 'baatly-call') : await documentPictureInPicture.requestWindow({ width: 400, height: pic ? 330 : 172 });
    if (!w) return;
    if (!root) return w.close();
    pip = w;
    w.document.title = 'BAATLY call';
    const css = w.document.createElement('link');
    css.rel = 'stylesheet';
    css.href = `${location.origin}/style.css`;
    w.document.head.append(css);
    w.document.documentElement.lang = 'en';
    w.document.body.append(root);
    root.style.transform = '';
    w.addEventListener('pagehide', () => {
      if (pip !== w) return;
      pip = null;
      if (root) document.body.append(root), draw(), play(), ui.render();
    });
    draw();
    play();
  } catch {}
}
/** "Click to return" in the chat. */
export function show() {
  if (pip) return pip.focus();
  look = 'big';
  draw();
}
function drag(e) {
  let from = null, at = [0, 0];
  e.addEventListener('pointerdown', (p) => {
    if (e.dataset.look !== 'small' || p.target.closest('button')) return;
    const r = e.getBoundingClientRect();
    from = [p.clientX, p.clientY, ...at, r];
    e.setPointerCapture(p.pointerId);
  });
  e.addEventListener('pointermove', (p) => {
    if (!from) return;
    const [x, y, ax, ay, r] = from, in_ = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
    at = [ax + in_(p.clientX - x, 8 - r.left, innerWidth - 8 - r.right), ay + in_(p.clientY - y, 8 - r.top, innerHeight - 8 - r.bottom)];
    e.style.setProperty('--x', `${at[0]}px`);
    e.style.setProperty('--y', `${at[1]}px`);
  });
  for (const t of ['pointerup', 'pointercancel']) e.addEventListener(t, () => (from = null));
  addEventListener('resize', () => ((at = [0, 0]), e.style.removeProperty('--x'), e.style.removeProperty('--y')));
}

// ------------------------------------------------------------------ ringing
let ac = null, loop = null;
/** 'ring': someone calls me. 'back': it rings there. Nothing: quiet. Made here, no sound file. */
function tone(what) {
  clearInterval(loop);
  loop = null;
  ac?.close().catch(() => {});
  ac = null;
  if (!what) return;
  try {
    ac = new AudioContext();
    ac.resume().catch(() => {});
    const a = ac;
    const note = (f, t, len, loud) => {
      const o = a.createOscillator(), g = a.createGain(), at = a.currentTime + t;
      o.frequency.value = f;
      g.gain.setValueAtTime(0, at);
      g.gain.linearRampToValueAtTime(loud, at + 0.02);
      g.gain.setValueAtTime(loud, at + len - 0.08);
      g.gain.linearRampToValueAtTime(0, at + len);
      o.connect(g).connect(a.destination);
      o.start(at);
      o.stop(at + len);
    };
    const once = what === 'back' ? () => [400, 450].forEach((f) => note(f, 0, 1, 0.06)) : () => [[659, 0], [784, 0.2], [988, 0.4], [784, 0.9], [988, 1.1], [1175, 1.3]].forEach(([f, t]) => (note(f, t, 0.34, 0.16), note(f * 2, t, 0.3, 0.035)));
    once();
    loop = setInterval(once, 3000);
  } catch {}
}

// ------------------------------------------------------------------ the notification
const can = !desk && 'Notification' in window && 'serviceWorker' in navigator;
let sw = null;
const kept = (k) => {
  try {
    return localStorage.getItem(k);
  } catch {
    return null;
  }
};
const keep = (k, v) => {
  try {
    localStorage.setItem(k, v);
  } catch {}
};
export const hidesNames = () => kept('hide-names') === '1';
export const hideNames = (on) => keep('hide-names', on ? '1' : '');
/** 'ask': not decided yet and not put away. 'off': the browser was told no. */
export const alerts = () => (!can ? 'none' : Notification.permission === 'granted' ? 'on' : Notification.permission === 'denied' ? 'off' : kept('no-alerts') === '1' ? 'later' : 'ask');
export const notNow = () => keep('no-alerts', '1');
export async function allowAlerts() {
  const p = await Notification.requestPermission();
  if (p === 'granted') register();
  return p === 'granted';
}
const register = () => can && !sw && navigator.serviceWorker.register('/sw.js').then((r) => (sw = r), () => {});
async function alertNow(s, missed) {
  if (desk) {
    const c = s.secret ? null : core.chatOf(s.peer);
    if (missed && !core.inView()) desk.alert({ id: `missed-${s.id}`, chat: c?.id, title: s.secret ? 'BAATLY' : s.name, body: `Missed ${s.video ? 'video' : 'voice'} call`, initials: c?.initials, color: c?.color });
    return;
  }
  if (!can || Notification.permission !== 'granted') return;
  await register();
  const r = await navigator.serviceWorker.ready;
  if (!missed && (cur !== s || s.state !== 'incoming')) return;
  const closed = s.secret || hidesNames();
  const what = `${missed ? 'Missed' : 'Incoming'} ${s.video ? 'video' : 'voice'} call`;
  if (missed) await unalert(); // one after the other: at the same time the new one sometimes got lost
  const put = () => r.showNotification(closed ? 'BAATLY' : s.name, {
    body: missed || closed ? what : [kind(s), s.why].filter(Boolean).join('\n'),
    icon: '/img/icon-192.png',
    badge: '/img/icon-192.png',
    tag: missed ? `missed-${s.id}` : 'call',
    renotify: !missed && !s.told,
    requireInteraction: !missed,
    data: missed ? { chat: s.secret ? null : s.peer } : { id: s.id },
    ...(missed ? {} : { actions: [{ action: 'accept', title: 'Accept' }, { action: 'decline', title: 'Decline' }] }),
  });
  await put();
  if (missed) {
    await new Promise((ok) => setTimeout(ok, 400));
    if (!(await r.getNotifications({ tag: `missed-${s.id}` })).length) await put();
  }
  s.told = true;
  if (!missed && (cur !== s || s.state !== 'incoming')) unalert();
}
/** A message that came while I was elsewhere. */
export async function alertMessage(c, title, body) {
  if (!can || Notification.permission !== 'granted') return;
  await register();
  const r = await navigator.serviceWorker.ready, no = hidesNames();
  if (c.unread) await r.showNotification(no ? 'BAATLY' : title, { body: no ? 'New message' : body, icon: '/img/icon-192.png', badge: '/img/icon-192.png', tag: `chat-${c.id}`, renotify: true, data: { cid: c.id } });
}
export const seenChat = (id) => (desk ? desk.seen(id) : sw?.getNotifications?.({ tag: `chat-${id}` }).then((l) => l.forEach((n) => n.close()), () => {}));
const unalert = () => sw?.getNotifications?.({ tag: 'call' }).then((l) => l.forEach((n) => n.close()), () => {});

/** In the desktop app a call goes on in its small window when I turn to something else, and comes back with me. */
let away;
function front(on) {
  clearTimeout(away);
  if (!cur || cur.state === 'ended') return;
  if (on) return void (pip && cur.state !== 'incoming' && pip.close());
  away = setTimeout(() => cur && cur.state !== 'ended' && !core.inView() && pop(), 250);
}

export function setup(parts) {
  ui = parts;
  core.answer({ event: (ev) => onEvent(ev).catch((e) => console.warn('call', ev.action, e?.name)), back: onBack, message: ui.message, front });
  if (can && Notification.permission === 'granted') register();
  navigator.serviceWorker?.addEventListener('message', ({ data: d }) => {
    if (d?.type !== 'call' || !st.me) return;
    if (d.cid) return void ui.openChat(d.cid);
    if (d.do === 'chat') return void (d.chat && ui.open(d.chat));
    if (cur?.id !== d.id) return;
    if (d.do === 'accept') accept();
    else if (d.do === 'decline') decline();
  });
  // Changed to another tab during a call: Chrome may open the small window by itself.
  try {
    navigator.mediaSession.setActionHandler('enterpictureinpicture', () => cur?.state === 'connected' && pop());
  } catch {}
  addEventListener('beforeunload', (e) => !desk && cur && !['incoming', 'ended'].includes(cur.state) && e.preventDefault());
  addEventListener('pagehide', () => {
    const s = cur;
    if (!s || ['incoming', 'ended'].includes(s.state) || (s.out && !s.placed)) return;
    fetch(`/v1/calls/${s.id}/signal`, { method: 'POST', keepalive: true, headers: { 'content-type': 'application/json' }, body: JSON.stringify({ action: 'end' }) }).catch(() => {});
  });
}
