// Calls with up to four people: three browsers and one that speaks as the phone app does.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { mkdirSync } from 'node:fs';
import { Phone, wait } from './phone.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');
const WEB = 'http://localhost:8797', SHOTS = process.env.SHOTS;
if (SHOTS) mkdirSync(SHOTS, { recursive: true });
const n = String(Date.now()).slice(-6), step = (t) => console.log('•', t);
const [me, neha, rak, far] = [await Phone.login(`93${n}01`, 'Suraj'), await Phone.login(`93${n}02`, 'Neha'), await Phone.login(`93${n}03`, 'Rakesh'), await Phone.login(`93${n}04`, 'Farida')];
const { group } = await me.call('POST', '/v1/groups', { name: 'Nukkad Team', members: [neha.id, rak.id] });
const browser = await chromium.launch({ channel: 'chromium', args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream', '--autoplay-policy=no-user-gesture-required', '--auto-accept-this-tab-capture'] });
const errors = [];
const until = async (f, what, ms = 20_000) => {
  for (const end = Date.now() + ms; Date.now() < end; await wait(100)) if (await f()) return;
  throw new Error(`not in time: ${what}`);
};
const names = { [me.id]: 'Suraj', [neha.id]: 'Neha', [rak.id]: 'Rakesh', [far.id]: 'Farida' };
/** Someone at a computer. */
async function at(who) {
  const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, permissions: ['microphone', 'camera', 'notifications'] }), page = await ctx.newPage(), links = [];
  page.on('console', (m) => /error|warning/.test(m.type()) && !/40[0149]|Failed to load resource/.test(m.text()) && errors.push(`${who.name}: ${m.text()}`));
  page.on('pageerror', (e) => errors.push(`${who.name}: ${e.stack}`));
  page.on('response', async (r) => r.url().endsWith('/v1/web/link') && links.push({ ...(await r.json()), pub: JSON.parse(r.request().postData()).pub }));
  await page.goto(WEB);
  while (!links.length) await wait(50);
  await who.approve(links[0].id, links[0].pub);
  const { [who.id]: _, ...people } = names, now = Date.now();
  const chat = (p) => ({ id: p.id, name: p.name, initials: p.name[0], color: 2, about: '', peer: p.id, dis: 0, msgs: [{ id: `x${p.name}`, t: 'Kab tak aaoge?', me: false, at: now - 60_000 }] });
  await who.history(0, 1, { v: 1, me: { id: who.id, name: who.name }, rr: true, people, chats: [...[me, neha, rak, far].filter((x) => x !== who).map(chat), ...(who === far ? [] : [{ id: 'g_' + group.id, gid: group.id, group: true, name: 'Nukkad Team', initials: 'NT', color: 4, mem: [me.id, neha.id, rak.id], adm: [me.id], sm: 'all', msgs: [{ id: 'g1', t: 'GST ho gaya', me: false, at: now - 1000, f: neha.id }] }])] });
  await page.locator('.row', { hasText: 'Kab tak' }).first().waitFor();
  const card = page.locator('.call');
  return {
    page, card, btn: (name) => card.getByRole('button', { name, exact: true }), says: (t) => card.getByText(t).first().waitFor({ timeout: 20_000 }),
    shot: (name) => SHOTS && page.screenshot({ path: `${SHOTS}/${name}.png` }),
    tile: (id) => card.locator(`.seat[data-who="${id}"]`),
    sees: (id) => until(() => page.evaluate((id) => { const v = document.querySelector(`.seat[data-who="${id}"] video`); if (!v || v.hidden || !v.videoWidth || v.currentTime < 0.2) return false; const c = Object.assign(document.createElement('canvas'), { width: 40, height: 30 }), g = c.getContext('2d'); g.drawImage(v, 0, 0, 40, 30); return g.getImageData(20, 4, 1, 1).data[1] > 60; }, id), `${who.name} sees ${names[id] ?? id}`),
    hears: (k) => until(() => page.evaluate((k) => [...document.querySelectorAll('audio')].filter((a) => a.srcObject?.getAudioTracks().some((t) => t.readyState === 'live' && !t.muted)).length === k, k), `${who.name} hears ${k}`),
  };
}
/** The phone app: tracks added plainly, one offer with all its routes. */
const pg = await (await browser.newContext({ permissions: ['microphone', 'camera'] })).newPage();
await pg.goto(WEB);
class App {
  constructor(who, id) {
    Object.assign(this, { who, id, on: true });
    this.loop();
  }
  sig = (to, kind, data) => this.who.call('POST', `/v1/gcalls/${this.id}/signal`, { to, kind, data: typeof data === 'string' ? data : JSON.stringify(data) });
  static peer = (id, offer) => pg.evaluate(async ([id, offer]) => {
    window.pcs ??= {};
    window.media ??= await navigator.mediaDevices.getUserMedia({ audio: true, video: true });
    pcs[id]?.close();
    const pc = (pcs[id] = new RTCPeerConnection());
    pc.ontrack = (e) => e.streams.length && ((window.got ??= {})[id] = e.streams[0]); // the phone takes nothing without a stream
    media.getTracks().forEach((t) => pc.addTrack(t, media));
    if (offer) await pc.setRemoteDescription(offer);
    await pc.setLocalDescription(offer ? await pc.createAnswer() : await pc.createOffer());
    if (pc.iceGatheringState !== 'complete') await new Promise((r) => ((pc.onicegatheringstatechange = () => pc.iceGatheringState === 'complete' && r()), setTimeout(r, 1500)));
    return { sdp: pc.localDescription.sdp, type: pc.localDescription.type };
  }, [id, offer]);
  async join() {
    const { people } = await this.who.call('POST', `/v1/gcalls/${this.id}/join`, { alive: true });
    for (const u of people) await this.sig(u, 'offer', await App.peer(u));
    return people;
  }
  async loop() {
    while (this.on) {
      const e = await this.who.next('gcall', (e) => e.callId === this.id && ['offer', 'answer'].includes(e.action), 500).catch(() => null);
      if (e?.action === 'offer') await this.sig(e.from, 'answer', await App.peer(e.from, JSON.parse(e.data)));
      if (e?.action === 'answer') await pg.evaluate(([id, a]) => pcs[id].setRemoteDescription(a), [e.from, JSON.parse(e.data)]);
    }
  }
  sees = (id) => until(() => pg.evaluate(async (id) => { let k = 0; (await window.pcs?.[id]?.getStats())?.forEach((x) => x.type === 'inbound-rtp' && x.kind === 'video' && (k = x.framesDecoded ?? 0)); return k > 5 && !!window.got?.[id]?.getVideoTracks().length; }, id), `the phone sees ${names[id]}`);
}

try {
  const [a, b, d] = await Promise.all([me, neha, far].map(at));

  step('A group video call from the computer: whom I choose rings, on all their devices');
  await a.page.locator('.row', { hasText: 'Nukkad Team' }).click();
  await a.page.getByRole('button', { name: 'Group video call' }).click();
  await a.page.locator('dialog').getByText('Choose up to 3 people').waitFor();
  assert.equal(await a.page.locator('dialog .row[aria-pressed="true"]').count(), 2);
  await a.shot('70-choose');
  await a.page.getByRole('button', { name: 'Start call' }).click();
  await a.says('Rakesh, ringing…');
  await b.says('Incoming group video call');
  await b.says('Suraj is calling');
  await b.shot('71-ring');
  const ring = await rak.next('gcall', (e) => e.action === 'ring');
  await neha.next('gcall', (e) => e.action === 'ring');
  await b.btn('Accept').click();
  assert.equal((await neha.next('gcall', (e) => e.action === 'taken')).how, 'answer');
  await Promise.all([a.sees(neha.id), b.sees(me.id), a.sees('me')]);
  await Promise.all([a.hears(1), b.hears(1)]);

  step('One on the phone app comes in, seen and heard by all');
  const app = new App(rak, ring.callId);
  assert.equal((await app.join()).length, 2);
  await Promise.all([a.sees(rak.id), b.sees(rak.id), app.sees(me.id), app.sees(neha.id)]);
  await a.hears(2);
  assert.equal(await a.card.locator('.seat').count(), 3);
  await until(() => a.card.locator('.seat.talk').count(), 'who speaks');
  await a.shot('72-three');

  step('Muted, camera off and back: the others see it');
  await b.btn('Mute').click();
  await until(() => a.tile(neha.id).locator('svg').last().isVisible(), 'muted sign');
  assert.equal(JSON.parse((await rak.next('gcall', (e) => e.action === 'state' && e.from === neha.id && JSON.parse(e.data).m)).data).m, true);
  await b.btn('Turn camera off').click();
  await until(() => a.tile(neha.id).locator('video').isHidden(), 'no picture');
  await b.btn('Turn camera on').click();
  await until(() => a.tile(neha.id).locator('video').isVisible(), 'picture');
  await a.sees(neha.id);
  await rak.call('POST', `/v1/gcalls/${app.id}/signal`, { to: me.id, kind: 'hold', data: 'on' });
  await a.says('Rakesh, on hold');
  await rak.call('POST', `/v1/gcalls/${app.id}/signal`, { to: me.id, kind: 'hold', data: 'off' });

  step('Emoji, on every screen');
  await a.btn('React').click();
  await a.btn('Send ❤️').click();
  await Promise.all([b.tile(me.id).locator('.flies span').waitFor(), a.tile('me').locator('.flies span').first().waitFor()]);
  assert.equal((await rak.next('gcall', (e) => e.action === 'react')).data, '❤️');
  await rak.call('POST', `/v1/gcalls/${app.id}/signal`, { to: me.id, kind: 'react', data: '😂' });
  await a.tile(rak.id).locator('.flies span').waitFor();
  await a.shot('73-emoji');
  await a.btn('React').click();

  step('Someone from outside the group is added; then it is full');
  await a.btn('Add people').click();
  await a.says('0 of 1');
  await a.card.locator('.cadd .row', { hasText: 'Farida' }).click();
  await a.shot('74-add');
  await a.btn('Add').click();
  await a.says('Farida, ringing…');
  await d.says('Suraj and others');
  await d.btn('Accept').click();
  await Promise.all([a.sees(far.id), b.sees(far.id), d.sees(me.id), d.sees(neha.id), d.sees(rak.id), app.sees(far.id)]);
  await wait(2500);
  await d.shot('75-four');
  await a.btn('Add people').click();
  await a.page.getByText('Up to 4 people can be in a call').waitFor();
  await a.btn('Make it smaller').click();
  await a.shot('76-small');

  step('One leaves, the others go on; the last one is told');
  await d.btn('End call').click();
  await until(async () => (await a.card.locator('.seat').count()) === 3, 'three again');
  await rak.call('POST', `/v1/gcalls/${app.id}/leave`, {});
  app.on = false;
  await until(async () => (await a.card.locator('.seat').count()) === 2, 'two');
  await b.btn('End call').click();
  await a.says('Everyone left');
  await a.card.waitFor({ state: 'detached' });

  step('Declined here: quiet on the phone; declined by all: over');
  const c2 = await rak.call('POST', '/v1/gcalls', { groupId: group.id, callId: `grp-x${n}`, video: false });
  await rak.call('POST', `/v1/gcalls/${c2.callId}/join`, { alive: true });
  await a.says('Incoming group voice call');
  await a.btn('Decline').click();
  assert.equal((await me.next('gcall', (e) => e.action === 'taken' && e.callId === c2.callId)).how, 'reject');
  await rak.next('gcall', (e) => e.action === 'declined' && e.from === me.id);
  await neha.call('POST', `/v1/gcalls/${c2.callId}/decline`, {});
  await b.says('Declined on your phone');
  await rak.call('POST', `/v1/gcalls/${c2.callId}/leave`, {});
  await Promise.all([a, b].map((x) => x.card.waitFor({ state: 'detached' })));

  step('A call between two becomes one between three, without ending');
  await a.page.locator('.row', { hasText: /^N?Neha/ }).first().click();
  await a.page.getByRole('button', { name: 'Voice call', exact: true }).click();
  await b.btn('Accept').click();
  await a.says(/^0:0\d$/);
  await a.btn('React').click();
  await a.btn('Send 👍').click();
  await b.card.locator('.flies span').waitFor();
  await a.btn('Add people').click();
  await a.card.locator('.cadd .row', { hasText: 'Farida' }).click();
  await a.btn('Add').click();
  await d.says('Suraj and others');
  await d.btn('Accept').click();
  await Promise.all([a.hears(2), b.hears(2), d.hears(2)]);
  assert.deepEqual([await a.card.locator('.seat').count(), await b.card.locator('.seat').count()], [3, 3]);
  assert.equal(await a.btn('Turn camera on').isHidden(), true);
  await a.shot('77-voice');
  await b.btn('End call').click();
  await d.btn('End call').click();
  await a.says('Everyone left');

  await wait(500);
  assert.deepEqual(errors, []);
  console.log('All good');
} catch (e) {
  console.log(e.stack ?? e, errors);
  if (SHOTS) for (const [i, c] of browser.contexts().entries()) for (const p of c.pages()) await p.screenshot({ path: `${SHOTS}/zz-g${i}.png` }).catch(() => {});
  process.exitCode = 1;
}
await browser.close();
[me, neha, rak, far].forEach((x) => x.close());
