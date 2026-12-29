const all = document.getElementById('all'), cards = new Map();
const el = (t, c, ...k) => {
  const e = document.createElement(t);
  if (c) e.className = c;
  e.append(...k);
  return e;
};
// Measured at once: a hidden window is never drawn, so waiting for that would be waiting forever.
const fit = () => own.size(cards.size ? all.getBoundingClientRect().height : 0);
function gone(key) {
  const c = cards.get(key);
  if (!c) return;
  clearTimeout(c.timer);
  c.e.remove();
  cards.delete(key);
  fit();
}
function ding() {
  try {
    const a = new AudioContext();
    [[784, 0], [1047, 0.12]].forEach(([f, t]) => {
      const o = a.createOscillator(), g = a.createGain(), at = a.currentTime + t;
      o.frequency.value = f;
      g.gain.setValueAtTime(0, at);
      g.gain.linearRampToValueAtTime(0.09, at + 0.015);
      g.gain.exponentialRampToValueAtTime(0.0001, at + 0.32);
      o.connect(g).connect(a.destination);
      o.start(at);
      o.stop(at + 0.34);
    });
    setTimeout(() => a.close(), 900);
  } catch {}
}
own.onCard((x) => {
  // One card for a chat: the newest message in it. Not while you are answering there.
  const key = x.chat ?? x.id, old = cards.get(key), typed = old?.e.querySelector('input')?.value;
  if (typed) return void (old.e.querySelector('.t span').textContent = x.body);
  gone(key);
  while (cards.size > 2) gone(cards.keys().next().value);
  const face = el('div', x.initials || x.pic ? `a c${(Number(x.color) || 0) % 7}` : 'a l');
  const pic = new Image();
  pic.alt = '';
  pic.src = typeof x.pic === 'string' && x.pic.startsWith('data:image/') ? x.pic : 'icon.svg';
  x.initials && !x.pic ? face.append(x.initials) : face.append(pic);
  const shut = el('button', 'x', '×');
  shut.setAttribute('aria-label', 'Close');
  shut.onclick = (e) => (e.stopPropagation(), gone(key));
  const head = el('div', 'h', face, el('div', 't', el('b', '', x.title), el('span', '', x.body)), shut);
  const e = el('div', 'c', head);
  head.onclick = () => (own.act({ do: 'open', id: x.id, chat: x.chat }), gone(key));
  if (x.reply && x.chat) {
    const i = el('input'), f = el('form', '', i, el('button', '', 'Send'));
    i.placeholder = 'Reply';
    i.setAttribute('aria-label', `Reply to ${x.title}`);
    f.onsubmit = (v) => {
      v.preventDefault();
      if (!i.value.trim()) return i.focus();
      own.act({ do: 'reply', chat: x.chat, text: i.value.trim() });
      gone(key);
    };
    e.append(f);
  }
  const c = { e, timer: 0 };
  const go = () => ((c.timer = setTimeout(() => (e.matches(':hover') || e.contains(document.activeElement) || e.querySelector('input')?.value ? go() : gone(key)), x.quiet ? 12_000 : 7000)));
  cards.set(key, c);
  all.append(e);
  go();
  fit();
  if (!x.quiet) ding();
});
own.onSeen((chat) => gone(chat));
