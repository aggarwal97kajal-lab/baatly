// Calls in the browser with someone on a phone, played here by another page that speaks as the phone app does.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { mkdirSync } from 'node:fs';
import * as C from '../public/js/crypto.js';
import { Phone, wait } from './phone.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');
const WEB = 'http://localhost:8797', SHOTS = process.env.SHOTS;
if (SHOTS) mkdirSync(SHOTS, { recursive: true });
const n = String(Date.now()).slice(-6), step = (t) => console.log('•', t);
const me = await Phone.login(`97${n}01`, 'Suraj');
const shivani = await Phone.login(`97${n}02`, 'Shivani');
const mummy = await Phone.login(`97${n}03`, 'Mummy');
// The whole browser: the small one of the tests has no notifications.
const browser = await chromium.launch({ channel: 'chromium', args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', '--autoplay-policy=no-user-gesture-required'] });
const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, permissions: ['microphone', 'camera', 'notifications'] });
const page = await ctx.newPage(), far = await (await browser.newContext({ permissions: ['microphone', 'camera'] })).newPage();
const errors = [];
page.on('console', (m) => /error|warning/.test(m.type()) && !/40[149]|Failed to load resource/.test(m.text()) && errors.push(m.text()));
page.on('pageerror', (e) => errors.push(String(e)));
const shot = (name) => SHOTS && page.screenshot({ path: `${SHOTS}/${name}.png` });
const card = page.locator('.call'), says = (t) => card.getByText(t).first().waitFor({ timeout: 15_000 });
const until = async (f, what, ms = 15_000) => {
  for (const end = Date.now() + ms; Date.now() < end; await wait(100)) if (await f()) return;
  throw new Error(`not in time: ${what}`);
};

/** The phone app's side of a call. */
class Far {
  static no = 0;
  constructor(who, id) {
    Object.assign(this, { who, id });
  }
  sig = (action, data) => this.who.call('POST', `/v1/calls/${this.id}/signal`, { action, ...(data ? { data: JSON.stringify(data) } : {}) });
  ev = (action, ms) => this.who.next('call', (e) => e.callId === this.id && e.action === action, ms);
  static async page(video) {
    await far.evaluate(async (video) => {
      window.pc?.close();
      const { iceServers } = { iceServers: [] };
      const pc = (window.pc = new RTCPeerConnection({ iceServers }));
      window.media = await navigator.mediaDevices.getUserMedia({ audio: true, video });
      media.getTracks().forEach((t) => pc.addTrack(t, media));
      window.whole = async () => {
        if (pc.iceGatheringState !== 'complete') await new Promise((r) => ((pc.onicegatheringstatechange = () => pc.iceGatheringState === 'complete' && r()), setTimeout(r, 1500)));
        return { sdp: pc.localDescription.sdp, type: pc.localDescription.type };
      };
    }, video);
  }
  static async call(who, to, video, note) {
    const c = new Far(who, `far-${n}-${++Far.no}`);
    await Far.page(video);
    const offer = await far.evaluate(async () => (await pc.setLocalDescription(await pc.createOffer()), whole()));
    await who.call('POST', '/v1/calls', { to, callId: c.id, video, offer: JSON.stringify(offer), ...(note ? { note } : {}) });
    return c;
  }
  async answered() {
    const a = JSON.parse((await this.ev('answer')).data);
    await far.evaluate((a) => pc.setRemoteDescription(a), a);
    this.routes();
  }
  async routes() {
    try {
      for (;;) await far.evaluate((c) => pc.addIceCandidate(c), JSON.parse((await this.ev('ice', 4000)).data));
    } catch {}
  }
  /** They offer something new, or agree to what the browser offers. */
  async agree() {
    const o = JSON.parse((await this.ev('reoffer')).data);
    const a = await far.evaluate(async (o) => (await pc.setRemoteDescription({ sdp: o.sdp, type: o.type }), await pc.setLocalDescription(await pc.createAnswer()), whole()), o);
    await this.sig('reanswer', { ...a, n: o.n });
  }
}
const stats = (p, kind, f) => p.evaluate(async ([kind, f]) => {
  let v = 0;
  (await pc.getStats()).forEach((x) => x.type === 'inbound-rtp' && x.kind === kind && (v = Math.max(v, x[f] ?? 0)));
  return v;
}, [kind, f]);
/** The page's own connection isn't in reach of a test: what it plays is. */
const hears = () => page.evaluate(() => document.querySelector('audio')?.srcObject?.getAudioTracks().some((t) => t.readyState === 'live' && !t.muted));
const sees = (sel) => page.evaluate((sel) => { const v = document.querySelector(sel); return !!v && !v.hidden && v.videoWidth > 0 && v.currentTime > 0.2; }, sel);

try {
  await far.goto(WEB);
  const links = [];
  page.on('response', async (r) => r.url().endsWith('/v1/web/link') && links.push({ ...(await r.json()), pub: JSON.parse(r.request().postData()).pub }));
  await page.goto(WEB);
  while (!links.length) await wait(50);
  await me.approve(links[0].id, links[0].pub);
  const chat = (p, name, x = {}) => ({ id: p.id, name, initials: name[0], color: 2, about: '', peer: p.id, dis: 0, msgs: [{ id: 'x' + name, t: 'Kab tak aaoge?', me: false, at: Date.now() - 60_000 }], ...x });
  await me.history(0, 1, { v: 1, me: { id: me.id, name: 'Suraj' }, rr: true, people: { [shivani.id]: 'Shivani', [mummy.id]: 'Mummy' }, chats: [chat(shivani, 'Shivani'), { id: mummy.id, hide: 1, peer: mummy.id }] });
  await page.locator('.row', { hasText: 'Shivani' }).click();
  await page.getByRole('button', { name: 'Voice call' }).waitFor();

  step('A voice call rings here and on my phone; answered here, my phone is quiet');
  const note = await C.seal(shivani.me, { ca: { r: 'Bill ke baare mein', m: 2, p: 1 } }, me.me.pub);
  const c1 = await Far.call(shivani, me.id, false, note);
  await says('Incoming voice call');
  await says('Bill ke baare mein, about 2 min, Important');
  await me.next('call', (e) => e.action === 'offer' && e.callId === c1.id);
  await c1.ev('ringing');
  await shot('20-incoming');
  await card.getByRole('button', { name: 'Accept' }).click();
  await c1.answered();
  assert.deepEqual([(await me.next('call', (e) => e.action === 'taken')).how], ['answer']);
  await until(() => stats(far, 'audio', 'packetsReceived').then((x) => x > 20), 'my voice there');
  await until(hears, 'their voice here');
  await says(/^0:0\d$/);
  await page.locator('.msgs').getByText('In call. Click to return').waitFor();
  await page.locator('.row', { hasText: 'Voice call, in call' }).waitFor();
  await shot('21-voice');
  // My phone's own ringing runs out: nothing happens to the call.
  assert.equal((await me.call('POST', `/v1/calls/${c1.id}/signal`, { action: 'end' })).elsewhere, true);

  step('Mute, then the camera, theirs, and my screen');
  await card.getByRole('button', { name: 'Mute' }).click();
  await says(/You are muted/);
  await card.getByRole('button', { name: 'Unmute' }).click();
  await card.getByRole('button', { name: 'Turn camera on' }).click();
  await c1.agree();
  assert.equal((await c1.ev('cam')).data, 'on');
  await until(() => stats(far, 'video', 'framesDecoded').then((x) => x > 5), 'my picture there');
  // They turn theirs on.
  const re = await far.evaluate(async () => {
    const t = (await navigator.mediaDevices.getUserMedia({ video: true })).getVideoTracks()[0];
    pc.addTrack(t, media);
    await pc.setLocalDescription(await pc.createOffer());
    return whole();
  });
  await c1.sig('reoffer', { ...re, n: 1 });
  await far.evaluate((a) => pc.setRemoteDescription({ sdp: a.sdp, type: a.type }), JSON.parse((await c1.ev('reanswer')).data));
  await until(() => sees('.call .far'), 'their picture here');
  await until(() => sees('.call .near'), 'my own small picture');
  await shot('22-video');
  await card.getByRole('button', { name: 'Share screen' }).click();
  assert.equal((await c1.ev('cam')).data, 'screen');
  await card.getByRole('button', { name: 'Stop sharing' }).click();
  assert.equal((await c1.ev('cam')).data, 'on');
  await card.getByRole('button', { name: 'Turn camera off' }).click();
  assert.equal((await c1.ev('cam')).data, 'off');
  await c1.who.call('POST', `/v1/calls/${c1.id}/signal`, { action: 'hold', data: 'on' });
  await says('On hold');
  await c1.who.call('POST', `/v1/calls/${c1.id}/signal`, { action: 'hold', data: 'off' });
  await card.getByRole('button', { name: 'Make it smaller' }).click();
  await shot('23-small');

  step('Its own small window, above all others');
  if (await page.evaluate(() => 'documentPictureInPicture' in window)) {
    const w = ctx.waitForEvent('page', { timeout: 6000 }).catch(() => null);
    await card.getByRole('button', { name: 'Keep on top of other windows' }).click();
    const pop = await w;
    const inside = await page.evaluate(() => document.pictureInPictureElement === null && window.documentPictureInPicture.window?.document.querySelector('.call')?.dataset.look);
    console.log('  small window:', inside, !!pop);
    if (inside) {
      assert.equal(inside, 'pip');
      assert.equal(await page.evaluate(() => getComputedStyle(documentPictureInPicture.window.document.querySelector('.call')).position), 'static');
      if (SHOTS && pop) await pop.screenshot({ path: `${SHOTS}/24-pip.png` }).catch(() => {});
      await until(hears, 'their voice, still');
      await page.evaluate(() => documentPictureInPicture.window.close());
      await card.waitFor();
    }
  }
  await card.getByRole('button', { name: 'End call' }).click();
  await c1.ev('end');
  await me.next('call', (e) => e.action === 'over' && e.callId === c1.id);
  await page.locator('.msgs .m', { hasText: /Voice call, \d+ sec/ }).waitFor();
  await card.waitFor({ state: 'detached' });

  step('Answered on my phone: quiet here');
  const c2 = await Far.call(shivani, me.id, true);
  await says('Incoming video call');
  await me.call('POST', `/v1/calls/${c2.id}/signal`, { action: 'answer', data: '{}' });
  await says('Answered on your phone');
  await card.waitFor({ state: 'detached' });
  await c2.sig('end');
  await page.locator('.msgs .m', { hasText: /Video call/ }).waitFor();

  step('No, from here');
  const c3 = await Far.call(shivani, me.id, false);
  await card.getByRole('button', { name: 'Decline' }).click();
  await c3.ev('reject');
  assert.equal((await me.next('call', (e) => e.action === 'taken' && e.callId === c3.id)).how, 'reject');
  await card.waitFor({ state: 'detached' });

  step('Behind other windows: an alert with Accept and Decline; a locked chat has no name in it');
  await page.evaluate(() => (document.hasFocus = () => false));
  const alerts = () => page.evaluate(async () => (await (await navigator.serviceWorker.ready).getNotifications()).map((x) => [x.title, x.body, x.tag.split('-')[0], x.actions.map((a) => a.title).join()]));
  const c4 = await Far.call(shivani, me.id, false);
  await until(async () => (await alerts()).length, 'the alert');
  assert.deepEqual(await alerts(), [['Shivani', 'Incoming voice call', 'call', 'Accept,Decline']]);
  await page.evaluate((id) => navigator.serviceWorker.dispatchEvent(new MessageEvent('message', { data: { type: 'call', id, do: 'accept' } })), c4.id);
  await c4.answered();
  await until(() => stats(far, 'audio', 'packetsReceived').then((x) => x > 5), 'my voice there');
  assert.deepEqual(await alerts(), []);
  await c4.sig('end');
  await says('Call ended');
  await card.waitFor({ state: 'detached' });
  const c5 = await Far.call(mummy, me.id, false);
  await says('Locked chat');
  await until(async () => (await alerts()).length, 'the alert');
  assert.deepEqual((await alerts()).map((x) => x.slice(0, 3)), [['BAATLY', 'Incoming voice call', 'call']]);
  await c5.sig('end');
  await says('Missed call');
  await until(async () => (await alerts()).some((x) => x[2] === 'missed'), 'the missed call', 5000).catch(async (e) => { console.log(await alerts()); throw e; });
  assert.deepEqual((await alerts()).map((x) => x.slice(0, 2)), [['BAATLY', 'Missed voice call']]);
  await card.waitFor({ state: 'detached' });
  await page.evaluate(() => (document.hasFocus = () => true));

  step('From here: a video call, both see and hear; then they are busy');
  await page.getByRole('button', { name: 'Video call' }).click();
  const got = await shivani.next('call', (e) => e.action === 'offer');
  assert.equal(got.video, true);
  const c6 = new Far(shivani, got.callId);
  await c6.sig('ringing');
  await says('Ringing…');
  await shot('25-calling');
  await Far.page(true);
  const answer = await far.evaluate(async (o) => (await pc.setRemoteDescription({ sdp: o.sdp, type: o.type }), await pc.setLocalDescription(await pc.createAnswer()), whole()), JSON.parse(got.offer));
  await c6.sig('answer', answer);
  await until(() => sees('.call .far'), 'their picture');
  await until(() => stats(far, 'video', 'framesDecoded').then((x) => x > 5), 'my picture there');
  await shot('26-video-out');
  // Someone else calls meanwhile.
  const c7 = await Far.call.call(null, mummy, me.id, false).catch((e) => e);
  assert.ok(!(c7 instanceof Error), String(c7));
  await c7.ev('busy');
  // The page is closed in the middle of a call: they are told.
  await page.close({ runBeforeUnload: false });
  await c6.ev('end');

  step('Opened while it rings');
  const c8 = await Far.call(shivani, me.id, false);
  const p2 = await ctx.newPage();
  await p2.goto(WEB);
  await p2.locator('.call').getByText('Incoming voice call').waitFor({ timeout: 15_000 });
  await c8.sig('end');
  await p2.locator('.call').waitFor({ state: 'detached' });
  await p2.locator('.row', { hasText: 'Missed voice call' }).waitFor();

  assert.deepEqual(errors, []);
  console.log('All good');
} catch (e) {
  if (SHOTS) await ctx.pages().at(-1)?.screenshot({ path: `${SHOTS}/zz-failed.png` }).catch(() => {});
  console.error(e, errors);
  process.exitCode = 1;
}
await browser.close();
for (const p of [me, shivani, mummy]) p.close();
