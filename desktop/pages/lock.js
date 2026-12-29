const $ = (id) => document.getElementById(id), say = (t, bad) => (($('say').textContent = t), $('say').classList.toggle('bad', !!bad));
$('f').onsubmit = async (e) => {
  e.preventDefault();
  if (!$('pin').value) return;
  const r = await own.pin($('pin').value);
  if (r?.ok) return;
  $('pin').value = '';
  $('pin').focus();
  say(r?.wait ? `Too many tries. Wait ${r.wait} seconds.` : 'Wrong PIN. Try again.', true);
};
$('forgot').onclick = () => (($('sure').hidden = false), $('no').focus());
$('no').onclick = () => (($('sure').hidden = true), $('pin').focus());
$('yes').onclick = () => (($('yes').disabled = true), own.forgot());
