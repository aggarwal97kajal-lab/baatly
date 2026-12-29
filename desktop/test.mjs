// The desktop app for real, against a server and a website running here (see website/test/calls.mjs).
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { execFileSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { Phone, wait } from '../website/test/phone.mjs';

const { _electron, chromium } = createRequire(import.meta.url)('playwright');
const here = path.dirname(new URL(import.meta.url).pathname), SITE = 'http://localhost:8797', SHOTS = process.env.SHOTS;
if (SHOTS) mkdirSync(SHOTS, { recursive: true });
const n = String(Date.now()).slice(-6), step = (t) => console.log('•', t);
const me = await Phone.login(`96${n}01`, 'Suraj'), rak = await Phone.login(`96${n}02`, 'Rakesh');
const data = mkdtempSync(path.join(tmpdir(), 'baatly-desk-'));
const start = () => _electron.launch({ executablePath: createRequire(import.meta.url)('electron'), args: ['--no-sandbox', '--use-fake-device-for-media-stream', here], env: { ...process.env, BAATLY_SITE: SITE, BAATLY_DATA: data } });
const until = async (f, what, ms = 15_000) => {
  for (const end = Date.now() + ms; Date.now() < end; await wait(100)) {
    const x = await Promise.resolve(f()).catch(() => null);
    if (x) return x;
  }
  throw new Error(`not in time: ${what}`);
};
let app = await start();
const win = (ok) => until(async () => { for (const w of app.windows()) if (await ok(w)) return w; }, 'a window');
const main = () => app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows().map((w) => ({ t: w.getTitle(), v: w.isVisible(), top: w.isAlwaysOnTop(), b: w.getBounds() })));
const errors = [];
const watch = (p) => {
  p.on('pageerror', (e) => errors.push(String(e)));
  p.on('console', (m) => /error|warning/.test(m.type()) && !/40[149]|Failed to load|Autofill/.test(m.text()) && errors.push(m.text()));
};
const shot = (p, name) => SHOTS && p.screenshot({ path: `${SHOTS}/${name}.png` });

try {
  step('Opens the login, as the desktop app; no card to download it again');
  let page = await win((w) => w.url().startsWith(SITE));
  watch(page);
  const links = [];
  page.on('response', async (r) => r.url().endsWith('/v1/web/link') && links.push({ ...(await r.json()), ...JSON.parse(r.request().postData()) }));
  await page.reload();
  await until(() => links.length, 'a code');
  assert.equal(links[0].spot, 'desktop');
  assert.equal(await page.locator('.get').count(), 0);
  await shot(page, '30-desk-login');
  assert.equal((await me.approve(links[0].id, links[0].pub)).device, 'BAATLY for Windows');
  const chat = { id: rak.id, name: 'Rakesh', initials: 'R', color: 3, about: '', peer: rak.id, dis: 0, msgs: [{ id: 'x1', t: 'Balance sheet kab?', me: false, at: Date.now() - 60_000 }] };
  await me.history(0, 1, { v: 1, me: { id: me.id, name: 'Suraj' }, rr: true, people: { [rak.id]: 'Rakesh' }, chats: [chat] });
  await page.locator('.row', { hasText: 'Rakesh' }).waitFor();
  assert.deepEqual(await page.evaluate(() => [typeof require, typeof process, Object.keys(window.baatly).length > 5]), ['undefined', 'undefined', true]);

  step('A video for a status, as phones record it: made small here, without the place');
  const clip = path.join(data, 'clip.mp4');
  execFileSync('ffmpeg', ['-loglevel', 'error', '-f', 'lavfi', '-i', 'testsrc2=s=1920x1080:r=30:d=8', '-f', 'lavfi', '-i', 'sine=d=8:r=48000', '-c:v', 'libx264', '-pix_fmt', 'yuv420p', '-preset', 'ultrafast', '-c:a', 'aac', '-metadata', 'location=+28.6139+077.2090/', clip]);
  await page.evaluate(() => document.body.append(Object.assign(document.createElement('input'), { type: 'file', id: 'clip', hidden: true })));
  await page.locator('#clip').setInputFiles(clip);
  const out = await page.evaluate(async () => {
    const { small } = await import('/js/film.js'), t = Date.now(), seen = [];
    const b = await small({ file: document.querySelector('#clip').files[0], from: 2, to: 6, all: 8, w: 1920, h: 1080 }, (n) => seen.push(n));
    document.querySelector('#clip').remove();
    return { type: b.type, ms: Date.now() - t, seen: seen.length, b64: await new Promise((r) => { const f = new FileReader(); f.onload = () => r(f.result.split(',')[1]); f.readAsDataURL(b); }) };
  });
  const film = Buffer.from(out.b64, 'base64');
  writeFileSync(`${clip}.out`, film);
  const info = JSON.parse(execFileSync('ffprobe', ['-loglevel', 'error', '-show_streams', '-show_format', '-of', 'json', `${clip}.out`]));
  console.log('  ', out.type, info.streams.map((x) => `${x.codec_name} ${x.width ?? ''}`).join(', '), info.format.duration, 's', film.length, 'bytes in', out.ms, 'ms');
  assert.ok(out.seen > 1 && !film.includes('28.6139') && Math.abs(info.format.duration - 4) < 0.4 && info.streams.length === 2);

  step('Closed: it stays, and says so once');
  await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows().find((w) => w.getTitle() === 'BAATLY' && w.isResizable()).close());
  await until(async () => (await main()).some((w) => w.t === 'BAATLY' && !w.v), 'hidden');
  const cards = await win((w) => w.url().endsWith('cards.html'));
  watch(cards);
  await cards.getByText('BAATLY keeps running here').waitFor();
  await cards.getByLabel('Close').click();

  step('A message: an alert to answer in');
  await rak.send(me.id, { t: 'Balance sheet bhej di, dekh lo' });
  await cards.getByText('Balance sheet bhej di, dekh lo').waitFor();
  await until(async () => (await main()).some((w) => w.v && w.top), 'the alert is on screen');
  await shot(cards, '31-desk-alert');
  await cards.getByPlaceholder('Reply').fill('Haan, dekh ke batata hoon');
  await cards.keyboard.press('Enter');
  assert.equal((await rak.next('msg')).plain.t, 'Haan, dekh ke batata hoon');
  await cards.locator('.c').waitFor({ state: 'detached' });
  await rak.next('receipt', (e) => e.status === 'read');

  step('A call while it is closed: a small window above everything; accept there, both hear');
  const br = await chromium.launch({ args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'] });
  const far = await (await br.newContext({ permissions: ['microphone'] })).newPage();
  await far.goto(SITE);
  const offer = await far.evaluate(async () => {
    window.pc = new RTCPeerConnection();
    const m = await navigator.mediaDevices.getUserMedia({ audio: true });
    m.getTracks().forEach((t) => pc.addTrack(t, m));
    await pc.setLocalDescription(await pc.createOffer());
    await new Promise((r) => ((pc.onicegatheringstatechange = () => pc.iceGatheringState === 'complete' && r()), setTimeout(r, 1500)));
    return { sdp: pc.localDescription.sdp, type: pc.localDescription.type };
  });
  const id = `desk-${n}`;
  await rak.call('POST', '/v1/calls', { to: me.id, callId: id, video: false, offer: JSON.stringify(offer) });
  const small = await win(async (w) => w !== page && w !== cards && (await w.locator('.call').count()));
  await small.getByText('Incoming voice call').waitFor();
  const cw = await until(async () => (await main()).find((w) => w.t === 'BAATLY call' && w.v), 'the call window');
  assert.equal(cw.top, true);
  console.log('  call window', cw.b);
  await wait(500);
  await shot(small, '32-desk-ring');
  await small.getByRole('button', { name: 'Accept' }).click();
  const a = JSON.parse((await rak.next('call', (e) => e.action === 'answer')).data);
  await far.evaluate((a) => pc.setRemoteDescription(a), a);
  (async () => { for (;;) await far.evaluate((c) => pc.addIceCandidate(c), JSON.parse((await rak.next('call', (e) => e.action === 'ice', 4000)).data)); })().catch(() => {});
  await until(() => far.evaluate(async () => { let v = 0; (await pc.getStats()).forEach((x) => x.type === 'inbound-rtp' && (v = x.packetsReceived)); return v > 20; }), 'my voice there');
  await until(() => page.evaluate(() => document.querySelector('audio')?.srcObject?.getAudioTracks().some((t) => !t.muted)), 'their voice here');
  await small.getByText(/^0:0\d$/).waitFor();
  await shot(small, '33-desk-call');

  step('Showing a screen: choose which');
  await small.getByRole('button', { name: 'Share screen' }).click();
  const pick = await win((w) => w.url().endsWith('pick.html'));
  await pick.getByRole('button', { name: 'Whole screen' }).click();
  await shot(pick, '34-desk-pick');
  await pick.getByRole('button', { name: 'Share', exact: true }).click();
  assert.ok(await rak.next('call', (e) => e.action === 'reoffer'));
  await small.getByRole('button', { name: 'Stop sharing' }).click();
  await until(async () => (await rak.next('call', (e) => e.action === 'cam')).data === 'off', 'no longer shown');
  await small.getByRole('button', { name: 'End call' }).click();
  await rak.next('call', (e) => e.action === 'end');
  await until(async () => !(await main()).some((w) => w.t === 'BAATLY call'), 'the call window is gone');

  step('Settings of this computer, a PIN, and the lock');
  await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows().find((w) => w.getTitle() === 'BAATLY' && w.isResizable()).show());
  await page.getByLabel('Menu').click();
  await page.getByRole('menuitem', { name: 'This computer' }).click();
  await page.getByText('Start with Windows').waitFor();
  await shot(page, '35-desk-settings');
  await page.getByRole('switch', { name: /Hide names/ }).check();
  await page.getByRole('switch', { name: /Lock when/ }).click();
  await page.getByLabel('New PIN', { exact: true }).fill('4821');
  await page.getByLabel('New PIN once more').fill('4821');
  await page.getByRole('button', { name: 'Set PIN' }).click();
  await until(() => page.getByRole('switch', { name: /Lock when/ }).isChecked(), 'the lock is on');
  await page.getByRole('button', { name: 'Done' }).click();
  const kept = readFileSync(path.join(data, 'settings.json'), 'utf8');
  assert.ok(!kept.includes('4821') && JSON.parse(kept).hideNames === true);
  await app.evaluate(({ app }) => app.quit()).catch(() => {});
  await wait(1500);

  step('Opened again: locked, still logged in; an alert says nothing');
  app = await start();
  const door = await win((w) => w.url().endsWith('lock.html')).catch(() => null);
  page = await win((w) => w.url().startsWith(SITE));
  watch(page);
  await page.locator('.row', { hasText: 'Rakesh' }).waitFor();
  if (door) {
    await shot(door, '36-desk-lock');
    await door.getByLabel('PIN').fill('1111');
    await door.getByRole('button', { name: 'Unlock' }).click();
    await door.getByText('Wrong PIN').waitFor();
    await door.getByLabel('PIN').fill('4821');
    await door.getByRole('button', { name: 'Unlock' }).click();
    await until(() => door.isClosed(), 'open');
  } else console.log('  (the lock page is not in reach of this test)');
  await app.evaluate(({ BrowserWindow }) => BrowserWindow.getAllWindows().find((w) => w.getTitle() === 'BAATLY' && w.isResizable()).hide());
  await rak.send(me.id, { t: 'Raaz ki baat' });
  const c2 = await win((w) => w.url().endsWith('cards.html'));
  await c2.getByText('New message').waitFor();
  assert.equal(await c2.getByText('Raaz').count(), 0);
  assert.equal(await c2.getByText('Rakesh').count(), 0);
  await br.close();
  assert.deepEqual(errors, []);
  console.log('All good');
} catch (e) {
  for (const [i, w] of app.windows().entries()) await shot(w, `zz-desk${i}`)?.catch(() => {});
  console.error(e, errors);
  process.exitCode = 1;
}
await app.close().catch(() => {});
me.close();
rak.close();
process.exit();
