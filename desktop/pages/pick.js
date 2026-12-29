let now = null;
const list = document.getElementById('list'), go = document.getElementById('go');
own.onSources((l) => {
  for (const s of l.sort((a, b) => b.screen - a.screen)) {
    const b = document.createElement('button'), p = document.createElement('span'), t = document.createElement('p');
    if (s.pic) {
      const i = new Image();
      i.src = s.pic;
      i.alt = '';
      p.append(i);
    }
    t.textContent = s.name;
    b.append(p, t);
    b.onclick = () => ((now = s.id), list.querySelector('.on')?.classList.remove('on'), b.classList.add('on'), (go.disabled = false));
    b.ondblclick = () => own.source(s.id);
    list.append(b);
  }
});
go.onclick = () => own.source(now);
document.getElementById('no').onclick = () => own.source(null);
addEventListener('keydown', (e) => e.key === 'Escape' && own.source(null));
