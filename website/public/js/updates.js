import * as core from './core.js';

// Stories, channels and communities.
const { st, api } = core;
let u, h, icon; // from ui.js
let tab = null, side = null, page = null;
const kept = (k) => {
  try {
    return JSON.parse(localStorage.getItem(k) ?? 'null');
  } catch {
    return null;
  }
};
const keep = (k, v) => {
  try {
    localStorage.setItem(k, JSON.stringify(v));
  } catch {}
};
const tried = async (f) => {
  try {
    return (await f()) ?? true;
  } catch (e) {
    u.toast(u.why(e));
    return false;
  }
};
const hue = (id) => [...id].reduce((a, x) => a + x.charCodeAt(0), 0) % 7;
const first = (n) => (n.match(/[\p{L}\p{N}]+/gu) ?? ['?']).slice(0, 2).map((w) => [...w][0].toUpperCase()).join('');
const plain = (name, id, cls = '') => h(`div.av.c${hue(id)}${cls}`, { 'aria-hidden': 'true' }, first(name));
const person = (id) => u.avatar(core.chatOf(id) ?? { id, peer: id, initials: first(id === st.me.id ? st.me.name || 'Me' : core.nameOf(id)), color: hue(id) });
const ago = (at) => {
  const m = Math.max(0, Math.round((core.now() - at) / 60_000));
  return m < 1 ? 'Just now' : m < 60 ? `${m} min ago` : m < 1440 && new Date(at).getDate() === new Date(core.now()).getDate() ? u.clock(at) : u.shortDay(at) === 'Yesterday' ? `Yesterday, ${u.clock(at)}` : u.shortDay(at);
};
const title = (t, ...ends) => h('header', {}, h('h1', {}, t), h('div', {}, ends));
const button = (i, t, f) => h('button.icon', { 'aria-label': t, title: t, onclick: f }, icon(i, 23));
const none = (t) => h('p.none', {}, t);
const start = (i, t, sub, ways) => h('section.page', { 'aria-label': t }, h('div.idle', {}, h('span.ci.huge', {}, icon(i, 42)), h('h2', {}, t), h('p', {}, sub), h('div.quick', {}, ways.map(([wi, wt, f]) => h('button', { onclick: f }, h('span.ci', {}, icon(wi, 24)), wt)))));

/** Shows this part. `parts`: where the list goes, and the way to put a page beside it. */
export function open(what, parts) {
  tab = what;
  ({ side, page } = parts);
  if (what === 'status') drawStories(), loadStories();
  if (what === 'channels') drawChannels(), loadChannels();
  if (what === 'community') drawPlaces(), loadPlaces();
}
export const close = () => ((tab = null), (channel = null));
/** Something for the dot on the left. */
export const fresh = () => ({ status: all.others.some((x) => !x.seen && !noticed.has(x.l.at(-1).id)), channels: channels.some(isNew) });

// ------------------------------------------------------------------ stories
let all = { own: [], others: [] }, noticed = new Set(kept('st-noticed') ?? []), asked = 0;
let loadingS = null, moreS = false;
export function loadStories() {
  if (loadingS) return (moreS = true), loadingS;
  return (loadingS = core.stories().then((x) => {
    all = x;
    asked = Date.now();
    if (tab === 'status') notice(), drawStories();
    u.render();
    watching?.fresh();
  }, () => {}).finally(() => {
    loadingS = null;
    if (moreS) (moreS = false), loadStories();
  }));
}
function notice() {
  noticed = new Set(all.others.map((x) => x.l.at(-1).id));
  keep('st-noticed', [...noticed]);
}
function ring(e, l) {
  const w = h('span.ring' + (l.every((x) => x.viewed || x.me) ? '.old' : ''), {}, e);
  return w;
}
function drawStories() {
  if (tab !== 'status') return;
  const { own, others } = all, rows = (l) => l.map((x) => h('button.row', { onclick: () => watch(x) }, ring(person(x.id), x.l), h('div', {}, h('b', {}, core.nameOf(x.id)), h('p.last', {}, h('span', {}, ago(x.l.at(-1).at))))));
  const mine = { id: st.me.id, l: own, me: true }, seen = others.filter((x) => x.seen), now = others.filter((x) => !x.seen), views = own.reduce((a, x) => Math.max(a, x.views ?? 0), 0);
  side.replaceChildren(title('Status', button('photo_camera', 'Photo or video status', newPhoto), button('edit', 'Text status', newText)), h('div.list', {},
    h('button.row', { onclick: () => (own.length ? watch(mine) : newText()) }, own.length ? ring(person(st.me.id), own) : person(st.me.id), h('div', {}, h('b', {}, 'My status'), h('p.last', {}, h('span', {}, own.length ? `${ago(own.at(-1).at)}${views ? `, seen by ${views}` : ''}` : 'Add an update')))),
    now.length > 0 && [h('p.sec', {}, 'Recent'), rows(now)], seen.length > 0 && [h('p.sec', {}, 'Viewed'), rows(seen)],
    !others.length && none(asked ? 'Updates of your contacts show up here for 24 hours.' : 'Loading…')));
  if (!side.dataset.st) (side.dataset.st = 1), page(start('motion_photos_on', 'Share a status', 'Photos, videos and words that go away after 24 hours. Only the people you allow on your phone see them.', [['title', 'Text', newText], ['photo_camera', 'Photo or video', newPhoto]]));
}

const COLOURS = [0xffc8553d, 0xff2a211c, 0xff1f7a5c, 0xff2b4fb8, 0xffb5651d, 0xff7446b8];
const css = (n) => `rgb(${[16, 8, 0].map((s) => ((Number(n) || 0) >>> s) & 255).join(',')})`;
const sized = (e, t) => (e.style.fontSize = `${t.length > 350 ? 19 : t.length > 160 ? 25 : t.length > 60 ? 33 : 42}px`);
async function share(d, go, p) {
  go.disabled = true;
  go.textContent = 'Sharing…';
  const n = await tried(async () => ({ n: await core.postStory(await p()) }));
  if (n) d.close(), u.toast(n.n ? `Shared with ${n.n} ${n.n === 1 ? 'person' : 'people'}` : 'Shared. Nobody can see it yet: none of your contacts are allowed or on BAATLY.'), loadStories();
  else (go.disabled = false), (go.textContent = 'Share');
}
export function newText() {
  let bg = COLOURS[0];
  const t = h('textarea', { placeholder: 'Type a status', 'aria-label': 'Status', maxlength: 700, oninput: () => (sized(t, t.value), (go.disabled = !t.value.trim())) }), box = h('div.words', {}, t);
  const go = h('button.btn', { disabled: true, onclick: () => share(d, go, () => ({ type: 'text', text: t.value.trim(), bg })) }, 'Share');
  const cols = h('div.cols', {}), draw = () => (cols.replaceChildren(...COLOURS.map((x, i) => {
    const b = h('button' + (x === bg ? '.on' : ''), { 'aria-label': `Colour ${i + 1}`, 'aria-pressed': String(x === bg), onclick: () => ((bg = x), draw()) });
    b.style.background = css(x);
    return b;
  })), (box.style.background = css(bg)));
  const d = u.dialog(h('h2', {}, 'Text status'), box, cols, h('div.do', {}, h('button.btn.soft', { onclick: () => d.close() }, 'Cancel'), go));
  d.classList.add('make');
  sized(t, '');
  draw();
  t.focus();
}
const choose = (f) => {
  const i = h('input', { type: 'file', accept: 'image/*,video/*', onchange: () => i.files[0] && f(i.files[0]) });
  i.click();
};
/** Drawn again: small enough, and without the place it was taken at. */
async function shrink(file) {
  const b = await createImageBitmap(file);
  for (const [side, q] of [[1440, 0.85], [1280, 0.78], [1080, 0.7], [800, 0.6]]) {
    const s = Math.min(1, side / Math.max(b.width, b.height)), k = u.drawn(b, Math.round(b.width * s), Math.round(b.height * s)), x = k.toDataURL('image/jpeg', q);
    if (x.length < 1_300_000) return x;
  }
  throw new core.ApiError(413, '', 'This photo is too large.');
}
export const newPhoto = () => choose(async (file) => {
  if (file.type.startsWith('video/') || /\.(mov|mp4|m4v|webm|mkv)$/i.test(file.name)) return newFilm(file);
  let pic;
  try {
    pic = await shrink(file);
  } catch {
    return u.toast("This file can't be shown as a photo.");
  }
  const t = h('textarea', { rows: 2, placeholder: 'Add a caption', 'aria-label': 'Caption', maxlength: 700 });
  const go = h('button.btn', { onclick: () => share(d, go, () => ({ type: 'photo', caption: t.value.trim(), img: pic.split(',')[1] })) }, 'Share');
  const d = u.dialog(h('h2', {}, 'Photo status'), h('img.big1', { src: pic, alt: 'Your photo' }), t, h('div.do', {}, h('button.btn.soft', { onclick: () => d.close() }, 'Cancel'), go));
  d.classList.add('make');
});

const LONGEST = 180; // seconds
const length = (s) => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;
/** A video: choose the part, then it is made small here and shared. */
async function newFilm(file) {
  const url = URL.createObjectURL(file), v = h('video', { playsInline: true, preload: 'auto' }), loaded = (e) => new Promise((ok, no) => {
    v.addEventListener(e, ok, { once: true });
    v.addEventListener('error', no, { once: true });
    setTimeout(no, 15_000);
  });
  v.muted = true;
  v.src = url;
  try {
    await loaded('loadeddata');
    if (!v.videoWidth || !Number.isFinite(v.duration)) {
      v.currentTime = 1e7; // some recordings only say how long they are at their end
      await loaded('seeked');
    }
    if (!v.videoWidth || !(v.duration > 0.5)) throw 0;
  } catch {
    URL.revokeObjectURL(url);
    return u.toast("This video can't be played here. Post it from your phone.");
  }
  const all = v.duration, least = Math.min(1, all), clamp = (x, a, b) => Math.max(a, Math.min(b, x));
  let from = 0, to = Math.min(all, LONGEST), busy = false, stop = false;
  const pic = (side) => {
    const s = Math.min(1, side / Math.max(v.videoWidth, v.videoHeight));
    return u.drawn(v, Math.round(v.videoWidth * s), Math.round(v.videoHeight * s));
  };
  const seek = async (t) => {
    if (Math.abs(v.currentTime - t) < 0.01) return;
    const done = loaded('seeked');
    v.currentTime = t;
    await done;
  };
  const pics = h('div.pics', {}), a = h('button.end', { role: 'slider', 'aria-label': 'Start' }), b = h('button.end.right', { role: 'slider', 'aria-label': 'End' }), part = h('div.part', {}, a, b), dark = [h('i', {}), h('i.right', {})], line = h('i.now', {}), strip = h('div.strip', {}, pics, dark, line, part), said = h('b', {});
  const draw = () => {
    dark[0].style.width = part.style.left = `${(100 * from) / all}%`;
    dark[1].style.width = part.style.right = `${100 - (100 * to) / all}%`;
    said.textContent = length(to - from);
    for (const [e, x] of [[a, from], [b, to]]) e.setAttribute('aria-valuenow', Math.round(x)), e.setAttribute('aria-valuemin', 0), e.setAttribute('aria-valuemax', Math.round(all)), e.setAttribute('aria-valuetext', length(x));
  };
  const move = (what, f, t, by) => {
    if (what === a) from = clamp(f + by, Math.max(0, t - LONGEST), t - least);
    else if (what === b) to = clamp(t + by, f + least, Math.min(all, f + LONGEST));
    else (from = clamp(f + by, 0, all - (t - f))), (to = from + (t - f));
    v.currentTime = what === b ? Math.max(from, to - 0.1) : from;
    draw();
  };
  strip.addEventListener('pointerdown', (e) => {
    if (busy) return;
    const x0 = e.clientX, [f, t, what] = [from, to, [a, b].find((k) => k.contains(e.target))], w = strip.clientWidth;
    strip.setPointerCapture(e.pointerId);
    v.pause();
    strip.onpointermove = (m) => move(what, f, t, ((m.clientX - x0) / w) * all);
    strip.onpointerup = strip.onpointercancel = () => {
      strip.onpointermove = strip.onpointerup = strip.onpointercancel = null;
      v.currentTime = from;
      v.play().catch(() => {});
    };
  });
  for (const k of [a, b]) k.addEventListener('keydown', (e) => {
    const by = { ArrowLeft: -1, ArrowRight: 1 }[e.key];
    if (by) e.preventDefault(), move(k, from, to, by);
  });
  const t = h('textarea', { rows: 2, placeholder: 'Add a caption', 'aria-label': 'Caption', maxlength: 700 });
  const mute = h('input', { type: 'checkbox', checked: true, onchange: () => (v.muted = !mute.checked) });
  const go = h('button.btn', { onclick: async () => {
    busy = go.disabled = true;
    const say = (n) => (go.textContent = `Sharing… ${Math.floor(n * 100)}%`);
    say(0);
    v.pause();
    v.controls = false;
    const n = await tried(async () => {
      await seek(from);
      const img = pic(720).toDataURL('image/jpeg', 0.75).split(',')[1];
      return { n: await core.postFilm({ file, from, to, all, mute: !mute.checked, w: v.videoWidth, h: v.videoHeight, img, caption: t.value.trim() }, say) };
    });
    busy = false;
    if (n) return d.close(), u.toast(n.n ? `Shared with ${n.n} ${n.n === 1 ? 'person' : 'people'}` : 'Shared. Nobody can see it yet: none of your contacts are allowed or on BAATLY.'), loadStories();
    go.disabled = false;
    go.textContent = 'Share';
  } }, 'Share');
  const d = u.dialog(h('h2', {}, 'Video status'), h('div.big1.film', {}, v), strip, h('div.len', {}, said, h('label', {}, mute, 'Sound'), all > LONGEST && h('span', {}, 'Up to 3 minutes. Drag to choose the part.')), t, h('div.do', {}, h('button.btn.soft', { onclick: () => d.close() }, 'Cancel'), go));
  d.classList.add('make');
  // While it is on its way, only the button closes it.
  d.addEventListener('cancel', (e) => busy && e.preventDefault());
  d.addEventListener('close', () => {
    stop = true;
    v.pause();
    URL.revokeObjectURL(url);
  });
  draw();
  for (let i = 0; i < 8 && !stop; i++) {
    await seek((all * (i + 0.5)) / 8).catch(() => {});
    pics.append(pic(160));
  }
  if (stop) return;
  v.muted = !mute.checked;
  v.currentTime = from;
  v.addEventListener('timeupdate', () => {
    line.style.left = `${(100 * v.currentTime) / all}%`;
    if (!v.paused && (v.currentTime >= to || v.currentTime < from - 0.7)) v.currentTime = from;
  });
  v.addEventListener('ended', () => ((v.currentTime = from), v.play().catch(() => {})));
  v.addEventListener('click', () => !busy && (v.paused ? v.play().catch(() => {}) : v.pause()));
  if (!busy) v.play().catch(() => {});
}

let watching = null;
/** One person's stories after another, like leafing through. */
function watch(who) {
  const line = who.me ? [who] : [...all.others.filter((x) => !x.seen), ...all.others.filter((x) => x.seen)];
  let p = Math.max(0, line.findIndex((x) => x.id === who.id)), i = Math.max(0, who.me ? 0 : who.l.findIndex((x) => !x.viewed)), timer, at = 0, long = 6000, still = false, song = null, film = null, coming = false, turn = 0;
  const bars = h('div.bars', {}), head = h('div.whose', {}), see = h('div.story', {}), foot = h('div.under2', {});
  const box = h('div.phone1', {}, see, bars, head, foot);
  const d = u.dialog(h('button.icon.shut', { 'aria-label': 'Close', onclick: () => d.close() }, icon('close', 26)), h('button.icon.prev', { 'aria-label': 'Back', onclick: () => step(-1) }, icon('chevron_left', 34)), box, h('button.icon.next', { 'aria-label': 'Next', onclick: () => step(1) }, icon('chevron_right', 34)));
  d.classList.add('view', 'watch');
  const slide = () => line[p]?.l[i];
  const hush = () => (song?.pause(), film?.pause(), (song = film = null), (coming = false));
  const step = (n) => {
    if (i + n >= 0 && i + n < line[p].l.length) i += n;
    else if (line[p + n]) (p += n), (i = n > 0 ? Math.max(0, line[p].l.findIndex((x) => !x.viewed)) : line[p].l.length - 1);
    else if (n > 0) return d.close();
    else i = 0;
    show();
  };
  const hold = (on) => ((still = on), [song, film].forEach((x) => x && (on ? x.pause() : x.play().catch(() => {}))));
  async function show() {
    const my = ++turn, x = slide();
    clearInterval(timer);
    hush();
    at = 0;
    still = false;
    if (!x) return d.close();
    bars.replaceChildren(...line[p].l.map((_, n) => h('i' + (n < i ? '.full' : ''), {}, h('b'))));
    head.replaceChildren(person(line[p].id), h('div', {}, h('b', {}, x.me ? 'My status' : core.nameOf(line[p].id)), h('small', {}, ago(x.at))), ...(x.me ? [h('button.icon', { 'aria-label': 'Delete', title: 'Delete', onclick: () => drop(x) }, icon('delete', 23))] : []));
    see.replaceChildren(h('p.wait', {}, 'Loading…'));
    see.style.background = '';
    under(x);
    let s;
    try {
      s = await core.story(x);
    } catch (e) {
      if (my !== turn) return;
      see.replaceChildren(h('p.wait', {}, e.status === 404 ? 'This status is no longer available.' : "Couldn't load it."));
      return;
    }
    if (my !== turn || !d.isConnected) return;
    if (s.url) see.replaceChildren(h('img', { src: s.url, alt: s.caption || 'Photo' }), ...(s.caption ? [h('p.cap', {}, s.caption)] : []));
    else {
      const t = h('p.say1', {}, s.text ?? '');
      sized(t, s.text ?? '');
      see.replaceChildren(t);
      see.style.background = css(s.bg);
    }
    if (s.rs) see.append(h('span.rs', {}, 'Reshared'));
    if (s.type === 'video') bring(s, my);
    long = Math.max(5000, Math.min(15_000, (s.text ?? s.caption ?? '').length * 60 + 3500));
    if (s.audio?.id) {
      long = Math.max(5000, Math.min(60_000, s.audio.dur || long));
      core.fetchFile({ id: `story-${s.audio.id}`, md: { type: 'voice', id: s.audio.id, k: s.audio.k } }).then((url) => {
        if (my !== turn) return;
        song = new Audio(`${url}#t=${(s.audio.start ?? 0) / 1000}`);
        song.play().catch(() => {});
      }, () => {});
    }
    if (!x.me && !x.viewed) {
      x.viewed = 1;
      line[p].seen = line[p].l.every((y) => y.viewed);
      api('POST', `/v1/status/${x.id}/view`, {}).catch(() => {});
    }
    const bar = bars.children[i].firstChild;
    timer = setInterval(() => {
      if (!d.isConnected) return clearInterval(timer);
      if (still || coming || (document.hidden && !film)) return;
      if (film) {
        if (film.ended) return step(1);
        bar.style.width = `${(100 * film.currentTime) / (film.duration || 1e9)}%`;
        return;
      }
      at += 50;
      bar.style.width = `${Math.min(100, (100 * at) / long)}%`;
      if (at >= long) step(1);
    }, 50);
  }
  /** The film, over its first picture. */
  async function bring(s, my) {
    coming = true;
    const load = h('span.load', { role: 'status' }, 'Loading…'), m = { id: `story-${s.v.id}`, md: { ...s.v, type: 'video' } };
    see.append(load);
    const tell = setInterval(() => m.p > 0 && (load.textContent = `Loading… ${Math.floor(m.p * 100)}%`), 200);
    try {
      const url = await core.fetchFile(m);
      if (my !== turn) return;
      const v = h('video', { playsInline: true, src: url });
      await new Promise((ok, no) => ((v.onloadeddata = ok), (v.onerror = no)));
      if (my !== turn) return;
      see.querySelector('img').after(v);
      film = v;
      if (!still) v.play().catch(() => {});
      load.remove();
    } catch {
      if (my === turn) load.textContent = "Couldn't load this video";
      return; // it stays until I go on
    } finally {
      clearInterval(tell);
    }
    coming = false;
  }
  function under(x) {
    if (x.me) return foot.replaceChildren(h('button.eyes', { onclick: () => eyes(x) }, icon('visibility', 22), `${x.views ?? 0}`, (x.likes ?? 0) > 0 && [icon('favorite', 19), `${x.likes}`]));
    const t = h('input', { placeholder: `Reply to ${core.nameOf(line[p].id)}`, 'aria-label': 'Reply', maxlength: 2000, onfocus: () => hold(true), onblur: () => t.value || hold(false) });
    const like = h('button.icon' + (x.liked ? '.on' : ''), { 'aria-label': x.liked ? 'Unlike' : 'Like', 'aria-pressed': String(!!x.liked), onclick: async () => {
      x.liked = x.liked ? 0 : 1;
      under(x);
      if (!(await tried(() => api('POST', `/v1/status/${x.id}/like`, { on: !!x.liked })))) (x.liked = x.liked ? 0 : 1), under(x);
    } }, icon(x.liked ? 'favorite' : 'favorite_border', 25));
    foot.replaceChildren(h('form', { onsubmit: async (e) => {
      e.preventDefault();
      const words = t.value.trim();
      if (!words) return;
      t.value = '';
      t.blur();
      await tried(() => answer(line[p].id, x, words));
    } }, t, h('button.icon', { 'aria-label': 'Send' }, icon('arrow_upward', 25))), like);
  }
  async function drop(x) {
    hold(true);
    if (!(await u.ask('Delete this status?', 'Nobody can see it any more.', 'Delete', true))) return hold(false);
    if (!(await tried(() => api('DELETE', `/v1/status/${x.id}`)))) return;
    all.own = all.own.filter((y) => y !== x);
    line[p].l = all.own;
    i = Math.min(i, all.own.length - 1);
    drawStories();
    all.own.length ? show() : d.close();
  }
  async function eyes(x) {
    hold(true);
    const r = await tried(() => api('GET', `/v1/status/${x.id}/views`));
    if (!r?.views) return hold(false);
    const l = r.views.sort((a, b) => (b.liked || b.reshared) - (a.liked || a.reshared) || b.at - a.at);
    const v = u.dialog(h('h2', {}, l.length === 1 ? 'Seen by 1 person' : `Seen by ${l.length}`), h('div.list', {}, l.length ? l.map((y) => h('div.row', {}, person(y.viewer_id), h('div', {}, h('b', {}, core.nameOf(y.viewer_id)), h('p.last', {}, h('span', {}, `${ago(y.at)}${y.reshared ? ', reshared it' : ''}`))), y.liked ? icon('favorite', 21, 'yes') : null)) : none('Nobody yet')), h('div.do', {}, h('button.btn', { onclick: () => v.close() }, 'OK')));
    v.addEventListener('close', () => hold(false));
  }
  d.addEventListener('keydown', (e) => {
    if (e.target.tagName === 'INPUT') return;
    if (e.key === 'ArrowRight') e.preventDefault(), step(1);
    if (e.key === 'ArrowLeft') e.preventDefault(), step(-1);
    if (e.key === ' ' && e.target.tagName !== 'BUTTON') e.preventDefault(), hold(!still);
  });
  see.addEventListener('pointerdown', () => hold(true));
  see.addEventListener('pointerup', () => hold(false));
  d.addEventListener('close', () => {
    turn++;
    clearInterval(timer);
    hush();
    watching = null;
    all.others.forEach((x) => (x.seen = x.l.every((y) => y.viewed)));
    drawStories();
    u.render();
  });
  watching = { fresh() {
    const x = slide(), now = x?.me && all.own.find((y) => y.id === x.id);
    if (now) (x.views = now.views), (x.likes = now.likes), under(x);
  } };
  show();
}
async function answer(id, x, words) {
  const s = await core.story(x), c = await core.chatWith(id);
  const no = core.canWrite(c);
  if (no) throw new core.ApiError(403, '', no);
  let th;
  if (s.url) {
    const i = new Image();
    i.src = s.url;
    await i.decode();
    const r = 160 / Math.min(i.naturalWidth, i.naturalHeight);
    th = u.drawn(i, Math.round(i.naturalWidth * Math.min(1, r)), Math.round(i.naturalHeight * Math.min(1, r))).toDataURL('image/jpeg', 0.6).split(',')[1];
    if (th.length > 26_000) th = undefined;
  }
  core.send(c, words, { sr: { n: core.nameOf(id), t: (s.url ? s.caption || (s.type === 'video' ? 'Video' : 'Photo') : s.text ?? '').split('\n')[0], ...(s.url ? {} : { bg: s.bg }), ...(th ? { th } : {}), id: x.id } });
  u.toast('Reply sent');
}

// ------------------------------------------------------------------ channels
let channels = [], ideas = [], channel = null, gotC = false;
const seenC = kept('ch-seen') ?? {};
const isNew = (c) => !c.mine && c.lastPost > (seenC[c.id] ?? 0);
const many = (n) => (n >= 1e6 ? `${(n / 1e6).toFixed(1)}M` : n >= 1e4 ? `${Math.round(n / 1e3)}K` : n >= 1e3 ? `${(n / 1e3).toFixed(1)}K` : String(n)).replace('.0', '');
const crowd = (n) => `${many(n)} follower${n === 1 ? '' : 's'}`;
async function loadChannels() {
  try {
    const [a, b] = await Promise.all([api('GET', '/v1/channels/mine'), tab === 'channels' ? api('GET', '/v1/channels/similar') : { channels: ideas }]);
    channels = a.channels;
    ideas = b.channels;
    gotC = true;
  } catch (e) {
    if (!gotC && tab === 'channels') u.toast(u.why(e));
  }
  drawChannels();
  u.render();
}
let findC = '', foundC = null, waitC;
function drawChannels() {
  if (tab !== 'channels') return;
  let list = side.querySelector('.list');
  if (!side.dataset.ch) {
    side.dataset.ch = 1;
    list = h('div.list', {});
    side.replaceChildren(title('Channels', button('add', 'Create channel', newChannel)), h('label.find', {}, icon('search', 21), h('input', { type: 'search', placeholder: 'Find channels', 'aria-label': 'Find channels', value: findC, oninput: (e) => {
      findC = e.target.value.trim().toLowerCase();
      clearTimeout(waitC);
      if (!findC) return (foundC = null), drawChannels();
      waitC = setTimeout(async () => {
        const q = findC, r = await tried(() => api('GET', `/v1/channels/explore?q=${encodeURIComponent(q)}`));
        if (r && q === findC) (foundC = r.channels), drawChannels();
      }, 300);
    } })), list);
    page(start('campaign', 'Follow what you care about', "News, jobs, sport and more. Posts are public, but nobody sees what you follow.", [['add', 'Create channel', newChannel], ['explore', 'Explore', () => side.querySelector('input').focus()]]));
  }
  const row = (c) => h('button.row' + (channel?.id === c.id ? '.on' : '') + (c.following && isNew(c) ? '.new' : ''), { onclick: () => openChannel(c) }, plain(c.name, c.id), h('div', {}, h('p', {}, h('b', {}, c.name), c.following && c.lastPost > 0 && h('time', {}, u.shortDay(c.lastPost))), h('p.last', {}, h('span', {}, c.following && c.lastText ? c.lastText.split('\n')[0] : crowd(c.followers)), c.following && isNew(c) && h('i.badge.small', { 'aria-label': 'New posts' }))));
  const offer = (c) => h('div.row.tap', { onclick: () => openChannel(c) }, plain(c.name, c.id), h('div', {}, h('b', {}, c.name), h('p.last', {}, h('span', {}, crowd(c.followers)))), h('button.btn.soft.slim', { onclick: (e) => (e.stopPropagation(), follow(c, true)) }, 'Follow'));
  if (foundC) return void list.replaceChildren(...(foundC.length ? foundC.map((c) => (c.following ? row(c) : offer(c))) : [none('Nothing found')]));
  list.replaceChildren(...channels.map(row), ...(ideas.length ? [h('p.sec', {}, 'Find channels to follow'), ...ideas.slice(0, 15).map(offer)] : []), ...(!channels.length && !ideas.length ? [none(gotC ? 'No channels yet. Create the first one.' : 'Loading…')] : []));
}
async function follow(c, on) {
  if (!(await tried(() => api(on ? 'POST' : 'DELETE', `/v1/channels/${c.id}/follow`, on ? {} : undefined)))) return;
  c.following = on;
  if (on) seen(c);
  if (channel?.id === c.id) openChannel(c);
  loadChannels();
}
const seen = (c) => ((seenC[c.id] = core.now() + 1000), keep('ch-seen', seenC));
function newChannel() {
  const name = h('input.pin', { placeholder: 'Channel name', 'aria-label': 'Channel name', maxlength: 60 }), about = h('textarea', { placeholder: 'What is it about?', 'aria-label': 'Description', maxlength: 500 }), go = h('button.btn', {}, 'Create');
  const d = u.dialog(h('h2', {}, 'New channel'), h('p', {}, 'Anyone on BAATLY can find it and read it. Only you can post.'), h('form', { onsubmit: async (e) => {
    e.preventDefault();
    if (name.value.trim().length < 2) return name.focus();
    go.disabled = true;
    const r = await tried(() => api('POST', '/v1/channels', { name: name.value.trim(), description: about.value.trim() }));
    go.disabled = false;
    if (r?.channel) d.close(), loadChannels(), openChannel(r.channel);
  } }, name, about, h('div.do', {}, h('button.btn.soft', { type: 'button', onclick: () => d.close() }, 'Cancel'), go)));
}
const FACES = ['❤️', '👍', '😂', '😮', '😢', '🙏'];
let turnC = 0;
async function openChannel(c, quietly) {
  const my = ++turnC;
  if (!quietly) {
    channel = c;
    drawChannels();
  }
  const r = await tried(() => api('GET', `/v1/channels/${c.id}`));
  if (!r?.channel || my !== turnC || tab !== 'channels') return;
  Object.assign(c, r.channel);
  if (c.following) seen(c);
  let posts = r.posts;
  const box = h('div.msgs', {}), draw = () => {
    const l = [...posts].reverse();
    let day = 0;
    box.replaceChildren(posts.length % 50 === 0 && posts.length ? h('button.older', { onclick: older }, 'Show older posts') : h('p.older', {}, icon('campaign', 17), c.description || 'Posts here are public'), ...l.flatMap((x) => {
      const n = new Date(x.at).setHours(0, 0, 0, 0), first = n !== day;
      day = n;
      return [first && h('p.day', {}, u.dayName(x.at)), post(c, x, () => ((posts = posts.filter((y) => y !== x)), draw()), draw)].filter(Boolean);
    }), ...(posts.length ? [] : [none(c.mine ? 'Write your first post below.' : 'No posts yet')]));
  };
  const older = async () => {
    const m = await tried(() => api('GET', `/v1/channels/${c.id}?before=${posts.at(-1).at}`));
    if (m?.posts) (posts = [...posts, ...m.posts]), draw();
  };
  const at = (b) => u.menu(b, c.mine ? [['delete', 'Delete channel', async () => {
    if (await u.ask(`Delete "${c.name}"?`, 'The channel and all its posts are gone for everyone.', 'Delete', true)) (await tried(() => api('DELETE', `/v1/channels/${c.id}`))) && again();
  }, 1]] : [['logout', 'Unfollow', () => follow(c, false), 1]]);
  page(h('section.page', { 'aria-label': c.name }, h('header', {}, h('button.icon.back', { 'aria-label': 'Back', onclick: u.backToList }, icon('arrow_back')), plain(c.name, c.id, '.s'), h('div.grow', {}, h('b', {}, c.name), h('small', {}, crowd(c.followers))), !c.following && h('button.btn.slim', { onclick: () => follow(c, true) }, 'Follow'), (c.mine || c.following) && h('button.icon', { 'aria-label': 'Channel options', title: 'Options', onclick: (e) => at(e.currentTarget) }, icon('more_vert', 24))), box, c.mine ? write(c, (x) => ((posts = [x, ...posts]), draw(), down())) : h('p.no', {}, c.following ? 'Only the admin can post here.' : 'Follow it to keep up with new posts.')), true);
  draw();
  const down = () => (box.scrollTop = box.scrollHeight);
  down();
  drawChannels();
  u.render();
}
function again() {
  channel = null;
  delete side.dataset.ch;
  drawChannels();
  loadChannels();
  u.backToList();
}
function post(c, x, gone, draw) {
  const md = x.media, inside = [];
  if (md?.id) {
    const m = (x.m ??= { id: `ch-${x.id}`, md, k: 2, t: '' }), url = core.ready(m), b = h('button.pic', { 'aria-label': 'Open photo', onclick: async () => {
      const y = await u.load(m);
      if (y) u.view(null, m, y);
    } }, url ? h('img', { src: url, alt: 'Photo' }) : h('span.on', {}, x.lost ? 'No longer there' : 'Loading…'));
    b.style.aspectRatio = String(Math.max(0.6, Math.min(1.8, (md.w || 4) / (md.h || 3))));
    if (!url && !x.lost) core.fetchFile(m).catch(() => (x.lost = true)).then(draw);
    inside.push(b);
  }
  if (x.text) inside.push(u.words(x.text));
  const mine = x.reactions.find((r) => r.mine)?.e;
  const react = async (e) => {
    const next = e === mine ? null : e;
    if (!(await tried(() => api('POST', `/v1/channels/${c.id}/posts/${x.id}/react`, { emoji: next })))) return;
    x.reactions = x.reactions.map((r) => (r.mine ? { ...r, n: r.n - 1, mine: false } : r)).filter((r) => r.n > 0);
    if (next) {
      const had = x.reactions.find((r) => r.e === next);
      had ? ((had.n += 1), (had.mine = true)) : x.reactions.push({ e: next, n: 1, mine: true });
    }
    draw();
  };
  const more = (b) => u.menu(b, [x.text && ['content_copy', 'Copy', () => navigator.clipboard.writeText(x.text).then(() => u.toast('Copied'), () => {})], md?.id && ['download', 'Save photo', () => u.save(x.m)], c.mine && ['delete', 'Delete post', async () => {
    if (await u.ask('Delete this post?', 'It is gone for everyone.', 'Delete', true)) (await tried(() => api('DELETE', `/v1/channels/${c.id}/posts/${x.id}`))) && gone();
  }, 1]], h('div.emo', { role: 'group', 'aria-label': 'React' }, FACES.map((e) => h('button' + (e === mine ? '.on' : ''), { 'aria-label': `React ${e}`, onclick: () => (u.closeMenu(), react(e)) }, e))));
  return h('div.m.gap' + (x.reactions.length ? '.rx' : ''), {}, h('div.b', {}, inside, h('footer', {}, h('span', {}, u.clock(x.at))), x.reactions.length > 0 && h('span.rxs', { 'aria-label': 'Reactions' }, x.reactions.map((r) => r.e).slice(0, 4).join(''), ` ${x.reactions.reduce((a, r) => a + r.n, 0)}`)), h('div.acts', {}, h('button', { 'aria-label': 'Post options', title: 'Options', onclick: (e) => more(e.currentTarget) }, icon('expand_more', 23))));
}
function write(c, done) {
  let pic = null;
  const t = h('textarea', { rows: 1, placeholder: 'Write a post', 'aria-label': `Post in ${c.name}`, maxlength: 4000, oninput: () => ((t.style.height = '47px'), (t.style.height = `${Math.min(160, t.scrollHeight)}px`)), onkeydown: (e) => e.key === 'Enter' && !e.shiftKey && !e.isComposing && (e.preventDefault(), send()) });
  const over = h('div'), show = () => over.replaceChildren(...(pic ? [h('div.over', {}, h('div', {}, h('b', {}, 'Photo'), h('span', {}, pic.name)), h('button.icon', { 'aria-label': 'Remove photo', onclick: () => ((pic = null), show()) }, icon('close', 21)))] : []));
  const go = h('button.round.go', { 'aria-label': 'Post', onclick: () => send() }, icon('arrow_upward', 26));
  const send = async () => {
    const text = t.value.trim();
    if ((!text && !pic) || go.disabled) return;
    go.disabled = true;
    const r = await tried(async () => {
      let media;
      if (pic) {
        const [md, f] = await u.prepare(pic);
        if (md.type !== 'image') throw new core.ApiError(400, '', "This file can't be shown as a photo.");
        media = await core.sendPhoto(f, md);
      }
      return api('POST', `/v1/channels/${c.id}/posts`, { text, ...(media ? { media } : {}) });
    });
    go.disabled = false;
    if (!r?.post) return;
    t.value = '';
    pic = null;
    show();
    t.style.height = '47px';
    done(r.post);
  };
  return h('div.write', {}, over, h('div.line', {}, h('button.round', { 'aria-label': 'Add a photo', title: 'Add a photo', onclick: () => choose((f) => ((pic = f), show())) }, icon('photo_camera', 24)), h('div.box', {}, t), go));
}

// ------------------------------------------------------------------ communities
let places = [], gotP = false;
async function loadPlaces() {
  const r = await tried(() => api('GET', '/v1/communities'));
  if (r?.communities) (places = r.communities), (gotP = true);
  drawPlaces();
}
const chatOf = (gid) => st.chats.get('g_' + gid) ?? [...st.chats.values()].find((c) => c.gid === gid);
const into = (gid) => tried(async () => u.openChat((chatOf(gid) ?? (await core.inGroup(gid))).id));
export function drawPlaces() {
  if (tab !== 'community') return;
  const sub = (gid, i, name, small, joined, p) => {
    const c = chatOf(gid), last = c?.msgs.at(-1), un = c?.unread > 0;
    return h('div.row.tap.sub' + (c && st.open === c.id ? '.on' : '') + (un ? '.new' : ''), { onclick: () => (joined ? into(gid) : join(p, gid)) }, h('span.ci.s', {}, icon(i, 21)), h('div', {}, h('p', {}, h('b', {}, name), joined && last && h('time', {}, u.shortDay(last.at))), h('p.last', {}, h('span', {}, joined && last ? u.short(last, c) : small), un && h('i.badge', {}, String(c.unread)))), !joined && h('button.btn.soft.slim', { onclick: (e) => (e.stopPropagation(), join(p, gid)) }, 'Join'));
  };
  const people = (n) => `${n} member${n === 1 ? '' : 's'}`;
  side.replaceChildren(title('Community', button('add', 'New community', newPlace)), h('div.list', {}, places.length ? places.map((p) => h('div.place', {}, h('div.row', {}, plain(p.name, p.id, '.sq'), h('div', {}, h('b', {}, p.name), h('p.last', {}, h('span', {}, p.about || `${p.groups.length} group${p.groups.length === 1 ? '' : 's'}`))), p.admin && button('add', `Add a group to ${p.name}`, () => addGroup(p))),
    p.member && sub(p.announce, 'campaign', 'Announcements', 'From the admins', true, p), p.groups.map((g) => sub(g.id, 'tag', g.name, people(g.members), g.joined, p)))) : none(gotP ? 'Bring groups together: one place for announcements, and a group for each topic.' : 'Loading…')));
}
async function join(p, gid) {
  if ((await tried(() => api('POST', `/v1/communities/${p.id}/groups/${gid}/join`, {})))) await loadPlaces(), into(gid);
}
/** Groups where I'm admin and that are in no community yet. */
const free = () => {
  const used = new Set(places.flatMap((p) => [p.announce, ...p.groups.map((g) => g.id)]));
  return [...st.chats.values()].filter((c) => c.gid && !c.hide && !c.left && (c.adm ?? []).includes(st.me.id) && !used.has(c.gid)).sort((a, b) => a.name.localeCompare(b.name));
};
function pickGroups(l, on, one, done) {
  const list = h('div.list', {}), draw = () => list.replaceChildren(...(l.length ? l.map((c) => h('button.row', { type: 'button', 'aria-pressed': one ? null : String(on.has(c.gid)), onclick: () => (one ? done(c.gid) : (on.has(c.gid) ? on.delete(c.gid) : on.add(c.gid), draw())) }, u.avatar(c), h('div', {}, h('b', {}, c.name)), !one && icon(on.has(c.gid) ? 'check_box' : 'check_box_outline_blank', 24, on.has(c.gid) ? 'yes' : ''))) : [none('You are not an admin of any other group.')]));
  draw();
  return list;
}
function newPlace() {
  const name = h('input.pin', { placeholder: 'Community name', 'aria-label': 'Community name', maxlength: 100 }), about = h('input.pin', { placeholder: 'What is it for?', 'aria-label': 'Description', maxlength: 500 }), on = new Set(), go = h('button.btn', {}, 'Create');
  const d = u.dialog(h('h2', {}, 'New community'), h('form', { onsubmit: async (e) => {
    e.preventDefault();
    if (!name.value.trim()) return name.focus();
    go.disabled = true;
    const r = await tried(() => api('POST', '/v1/communities', { name: name.value.trim(), about: about.value.trim(), groups: [...on] }));
    go.disabled = false;
    if (r?.community) d.close(), await loadPlaces(), into(r.community.announce);
  } }, name, about, h('p.sec', {}, 'Your groups in it'), pickGroups(free(), on), h('div.do', {}, h('button.btn.soft', { type: 'button', onclick: () => d.close() }, 'Cancel'), go)));
}
function addGroup(p) {
  const d = u.dialog(h('h2', {}, `Add a group to ${p.name}`), pickGroups(free(), null, true, async (gid) => {
    if (await tried(() => api('POST', `/v1/communities/${p.id}/groups`, { groupId: gid }))) d.close(), loadPlaces();
  }), h('div.do', {}, h('button.btn.soft', { onclick: () => d.close() }, 'Cancel')));
}

// ------------------------------------------------------------------ news
let soon = {};
const later = (k, f) => (clearTimeout(soon[k]), (soon[k] = setTimeout(() => st.me && f(), 700)));
export function setup(parts) {
  u = parts;
  ({ h, icon } = parts);
  core.onNews((k, ev) => {
    if (k === 'status') later('s', loadStories);
    if (k === 'channel') later('c', async () => (await loadChannels(), channel && (!ev?.channel || ev.channel === channel.id) && !document.querySelector('.page textarea')?.value && openChannel(channel, true)));
  });
  // Stories end, and one may have been missed.
  setInterval(() => st.me && st.online && Date.now() - asked > 10 * 60_000 && loadStories(), 60_000);
}
/** Logged in: what is new, for the dots. */
export const begin = () => (loadStories(), loadChannels());
export function forget() {
  all = { own: [], others: [] };
  channels = ideas = places = [];
  channel = null;
  gotC = gotP = false;
  asked = 0;
}
