// The whole of BAATLY Web in a real browser, against the real server (both running locally).
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { mkdirSync } from 'node:fs';
import * as C from '../public/js/crypto.js';
import { Phone, wait } from './phone.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');
const WEB = 'http://localhost:8797';
const SHOTS = process.env.SHOTS;
if (SHOTS) mkdirSync(SHOTS, { recursive: true });
const n = String(Date.now()).slice(-6);
const step = (t) => console.log('•', t);

const me = await Phone.login(`98${n}01`, 'Suraj');
const rakesh = await Phone.login(`98${n}02`, 'Rakesh K');
const neha = await Phone.login(`98${n}03`, 'Neha');
const mummy = await Phone.login(`98${n}04`, 'Mummy');
const { group } = await me.call('POST', '/v1/groups', { name: 'Nukkad Team', members: [rakesh.id, neha.id] });

const browser = await chromium.launch({ args: ['--use-fake-device-for-media-stream', '--use-fake-ui-for-media-stream'] });
const ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, acceptDownloads: true });
// This computer's clock is more than three days slow, as on the first real one it ran on.
const OFF = 82 * 3600_000 + 47 * 60_000;
await ctx.addInitScript((off) => {
  const D = Date;
  window.Date = class extends D {
    constructor(...a) {
      a.length ? super(...a) : super(D.now() - off);
    }
    static now = () => D.now() - off;
  };
}, OFF);
const page = await ctx.newPage();
const errors = [];
page.on('console', (m) => /error|warning/.test(m.type()) && !/40[14]|Failed to load resource/.test(m.text()) && errors.push(m.text()));
page.on('pageerror', (e) => errors.push(String(e)));
const shot = (name, p = page) => SHOTS && p.screenshot({ path: `${SHOTS}/${name}.png` });
const text = (t, o) => page.getByText(t, o).first().waitFor({ timeout: 15_000 });

try {
  step('QR code: only the right phone link logs in, cookie out of reach');
  await page.goto(WEB);
  await page.locator('.tile svg.code path').waitFor();
  await text('New code in');
  await shot('01-login');
  // What the camera would read.
  const links = [];
  page.on('response', async (r) => r.url().endsWith('/v1/web/link') && links.push({ ...(await r.json()), pub: JSON.parse(r.request().postData()).pub }));
  await page.reload();
  await page.locator('.tile svg.code path').waitFor();
  while (!links.length) await wait(50);
  const linked = await me.approve(links[0].id, links[0].pub);
  assert.match(linked.device, /Chrome on (Linux|Windows)/);
  await text('Loading your chats');
  await shot('02-loading');
  assert.equal(await page.evaluate(() => document.cookie), '');
  assert.equal(me.got.some((x) => JSON.stringify(x).includes('token')), false);

  step('First the newest chats, then the older ones');
  const now = Date.now(), M = (id, t, mine, min, x = {}) => ({ id, t, me: mine, at: now - min * 60_000, s: mine ? 3 : 0, ...x });
  const old = Array.from({ length: 700 }, (_, i) => M(`old${i}`, `Purana message ${i}`, i % 3 === 0, 60 * 24 * 3 + 700 - i));
  const chat = (p, name, msgs, x = {}) => ({ id: p.id, name, initials: name[0], color: 2, about: '', peer: p.id, dis: 0, msgs, ...x });
  await me.history(0, 3, {
    v: 1, me: { id: me.id, name: 'Suraj' }, rr: true, people: { [rakesh.id]: 'Rakesh', [neha.id]: 'Neha', [mummy.id]: 'Mummy' },
    chats: [
      chat(rakesh, 'Rakesh', [M('a1', 'Bhai, office ke 4 laptop chahiye', false, 9), M('a2', 'Quotation bhej doge?', false, 8)], { unread: 2 }),
      { id: 'g_' + group.id, gid: group.id, group: true, name: 'Nukkad Team', initials: 'NT', color: 4, mem: [me.id, rakesh.id, neha.id], adm: [me.id], sm: 'all', msgs: [M('g1', 'GST return file ho gaya', false, 40, { f: neha.id })] },
      { id: mummy.id, hide: 1, peer: mummy.id },
    ],
  });
  await text('Quotation bhej doge?');
  assert.equal(await page.getByText('Mummy').count(), 0, 'a locked chat must not be there');
  assert.equal(await page.locator('.badge').first().textContent(), '2');
  assert.equal(await page.title(), '(1) BAATLY Web');
  await page.locator('.row', { hasText: 'Rakesh' }).click();
  await text('Syncing older messages. Click to see progress.');
  const read = await rakesh.next('receipt', (e) => e.status === 'read');
  assert.deepEqual(read.msgIds, ['a1', 'a2']);
  assert.equal((await me.next('self', (e) => e.plain.k === 'read')).plain.c, rakesh.id);
  await page.locator('button.older').click();
  await text('To see your full chat history, check your phone.');
  await shot('03-syncing');
  await page.getByRole('button', { name: 'OK' }).click();
  await me.history(1, 3, { m: { [rakesh.id]: old.slice(350) } });
  await me.history(2, 3, { m: { [rakesh.id]: old.slice(0, 350) } });
  await page.locator('button.older').waitFor({ state: 'detached', timeout: 15_000 });
  await page.locator('.msgs').evaluate(async (b) => {
    for (let i = 0; i < 25; i++) (b.scrollTop = 0), await new Promise((r) => setTimeout(r, 40));
  });
  await page.getByText('Purana message 0', { exact: true }).waitFor();
  await page.getByLabel('Go to the newest message').click();

  step('Typing, sending, ticks, and the same on the phone');
  await page.locator('textarea').fill('Haan, 10 minute mein bhejta hoon');
  await rakesh.next('typing', (e) => e.typing && e.from === me.id);
  await page.keyboard.press('Enter');
  const m1 = await rakesh.next('msg');
  assert.equal(m1.plain.t, 'Haan, 10 minute mein bhejta hoon');
  assert.ok(Math.abs(m1.plain.ts - Date.now()) < 5000, 'the real time, not the one of this computer');
  assert.match(await page.locator('.msgs > .m').last().textContent(), /10 minute mein bhejta/, 'it is the newest in the chat');
  const copy = await me.next('self', (e) => e.plain.k === 'out');
  assert.deepEqual([copy.plain.u, copy.plain.id, copy.plain.p.t], [rakesh.id, m1.msgId, m1.plain.t]);
  await rakesh.call('POST', '/v1/receipts', { to: me.id, msgIds: [m1.msgId], status: 'read' });
  await page.locator('.m.me', { hasText: '10 minute' }).getByLabel('Read').waitFor();
  await rakesh.call('POST', '/v1/typing', { to: me.id, typing: true });
  await text('typing…');
  await rakesh.send(me.id, { t: '↪ Haan, 10 minute mein bhejta hoon\nTheek hai, GST ke saath bhejna\nhttps://example.com/a?b=1.' });
  await page.locator('.m .q', { hasText: '10 minute' }).waitFor();
  assert.equal(await page.locator('.txt a').getAttribute('href'), 'https://example.com/a?b=1');

  step('Nothing in a message becomes part of the page');
  await rakesh.send(me.id, { t: '<img src=x onerror=alert(1)><b>hi</b>' });
  await text('<img src=x onerror=alert(1)><b>hi</b>');
  assert.equal(await page.locator('.msgs b, .msgs img').count(), 0);

  step('From my phone it shows here too, with reactions, edits and deletes');
  const mine = await me.send(rakesh.id, { t: 'Phone se likha' });
  await me.self({ k: 'out', id: mine, u: rakesh.id, p: { t: 'Phone se likha', ts: Date.now() } });
  await text('Phone se likha');
  await rakesh.next('msg', (e) => e.msgId === mine);
  await rakesh.send(me.id, { rx: { m: mine, e: '❤️' } }, { silent: true });
  await page.locator('.rxs', { hasText: '❤️' }).waitFor();
  await me.self({ k: 'out', id: C.newId(), u: rakesh.id, p: { edit: { id: mine, t: 'Phone se badla' }, ts: Date.now() }, s: 1 });
  await text('Phone se badla');
  const wrong = await rakesh.send(me.id, { t: 'Galti se gaya' });
  await text('Galti se gaya');
  await neha.send(me.id, { del: wrong, ts: Date.now() }, { silent: true });
  await wait(600);
  assert.equal(await page.getByText('Galti se gaya').count() > 0, true, 'only its writer can delete it');
  await rakesh.send(me.id, { del: wrong, ts: Date.now() }, { silent: true });
  await text('This message was deleted');

  step('React, reply, edit and delete from here');
  const theirs = page.locator('.m', { hasText: 'Theek hai, GST' });
  await theirs.hover();
  await theirs.getByLabel('Message options').click();
  await shot('04-menu');
  await page.getByLabel('React 👍').click();
  assert.equal((await rakesh.next('msg', (e) => e.plain.rx)).plain.rx.e, '👍');
  await theirs.hover();
  await theirs.getByRole('button', { name: 'Reply' }).click();
  await page.locator('.over', { hasText: 'Theek hai' }).waitFor();
  await shot('15-reply');
  await page.getByLabel('No reply').click();
  await theirs.hover();
  await theirs.getByLabel('Message options').click();
  await page.getByRole('menuitem', { name: 'Reply' }).click();
  await page.locator('textarea').fill('Pakka');
  await page.keyboard.press('Enter');
  const m2 = await rakesh.next('msg', (e) => e.plain.t?.endsWith('Pakka'));
  assert.equal(m2.plain.t, '↪ Theek hai, GST ke saath bhejna https://example.com/a?b=1.\nPakka');
  const own = page.locator('.m.me', { hasText: 'Pakka' });
  await own.getByLabel('Sent').waitFor();
  await own.hover();
  await own.getByLabel('Message options').click();
  await page.getByRole('menuitem', { name: 'Edit' }).click();
  await page.locator('dialog textarea').fill('Pakka wala');
  await page.getByRole('button', { name: 'Save' }).click();
  assert.equal((await rakesh.next('msg', (e) => e.plain.edit)).plain.edit.t.split('\n')[1], 'Pakka wala');
  await page.locator('dialog').waitFor({ state: 'detached' });
  await own.hover();
  await own.getByLabel('Message options').click();
  await page.getByRole('menuitem', { name: 'Delete for everyone' }).click();
  await page.getByRole('button', { name: 'Delete', exact: true }).click();
  assert.equal((await rakesh.next('msg', (e) => e.plain.del)).plain.del, m2.msgId);

  step('A photo, a file dropped on the chat, and a big one');
  const png = await page.evaluate(async () => {
    const k = document.createElement('canvas');
    k.width = 900; k.height = 600;
    const x = k.getContext('2d');
    x.fillStyle = '#C8553D'; x.fillRect(0, 0, 900, 600); x.fillStyle = '#FBF6EF'; x.fillRect(200, 150, 500, 300);
    return k.toDataURL('image/png').split(',')[1];
  });
  await page.locator('input[type=file]').setInputFiles({ name: 'dukaan.png', mimeType: 'image/png', buffer: Buffer.from(png, 'base64') });
  await page.getByPlaceholder('Add a caption').fill('Dukaan ki photo');
  await shot('05-send');
  await page.getByRole('button', { name: 'Send', exact: true }).last().click();
  const pic = (await rakesh.next('msg', (e) => e.plain.md?.type === 'image')).plain;
  assert.deepEqual([pic.t, pic.md.w, pic.md.h, pic.md.mime], ['Dukaan ki photo', 900, 600, 'image/webp']);
  const raw = async (md, from, to) => (await fetch(`http://127.0.0.1:8799/v1/media/${md.id}`, { headers: { authorization: `Bearer ${rakesh.token}`, ...(to ? { range: `bytes=${from}-${to}` } : {}) } })).arrayBuffer();
  assert.equal(Buffer.from(await C.unlock(await raw(pic.md), C.unb64(pic.md.k))).subarray(8, 12).toString(), 'WEBP');
  await page.locator('.pic img[src^="blob:"]').first().waitFor();
  const drop = async (name, bytes) => {
    const dt = await page.evaluateHandle(([name, bytes]) => {
      const d = new DataTransfer();
      d.items.add(new File([new Uint8Array(bytes).map((_, i) => i % 251)], name, { type: 'application/pdf' }));
      return d;
    }, [name, bytes]);
    await page.dispatchEvent('.msgs', 'dragenter', { dataTransfer: dt });
    await text('Drop to send to Rakesh');
    if (name === 'Quotation.pdf') await shot('06-drop');
    await page.dispatchEvent('.msgs', 'drop', { dataTransfer: dt });
    await page.getByRole('button', { name: 'Send', exact: true }).last().click();
    return (await rakesh.next('msg', (e) => e.plain.md?.name === name, 60_000)).plain.md;
  };
  const pdf = await drop('Quotation.pdf', 2_400_000);
  assert.equal(new Uint8Array(await C.unlock(await raw(pdf), C.unb64(pdf.k)))[1000], 1000 % 251);
  const big = await drop('bada.pdf', 20 * 1024 * 1024);
  assert.deepEqual([big.cv, big.cs, big.size], [2, 8388608, 20971520]);
  const box = await C.pieces(C.unb64(big.k)), at = 8388608 + 16;
  assert.equal(new Uint8Array(await box.unlock(await raw(big, at, 2 * at - 1), 1))[5], (8388608 + 5) % 251);
  const dl = page.waitForEvent('download');
  await page.getByLabel('Download Quotation.pdf').click();
  assert.equal((await dl).suggestedFilename(), 'Quotation.pdf');

  step('Files that come in: a photo, a sticker, view once');
  const inPic = await rakesh.file(Buffer.from(png, 'base64'));
  await rakesh.send(me.id, { t: 'Ye dekho', md: { type: 'image', name: 'x.png', mime: 'image/png', w: 900, h: 600, thumb: png.slice(0, 0), ...inPic } });
  await page.locator('.m:not(.me) .pic img[src^="blob:"]').waitFor();
  await page.locator('.m:not(.me) .pic').click();
  await page.locator('dialog.view img').waitFor();
  await page.getByLabel('Close').click();
  await rakesh.send(me.id, { t: '', md: { type: 'image', once: true, ...inPic } });
  await text('View once photo. Open it on your phone.');
  const evil = await rakesh.file(Buffer.from('<script>alert(1)</script>'));
  await rakesh.send(me.id, { t: '', md: { type: 'doc', name: '../x.html', mime: 'text/html', ...evil } });
  const d2 = page.waitForEvent('download');
  await page.getByLabel('Download ../x.html').click();
  assert.equal((await d2).suggestedFilename(), '_x.html');

  step('A sticker: there at once, on both sides, and nothing is uploaded');
  await page.getByLabel('Emoji and stickers').click();
  await page.getByRole('button', { name: '🎉', exact: true }).click();
  assert.equal(await page.locator('textarea').inputValue(), '🎉');
  await page.locator('textarea').fill('');
  await page.getByRole('tab', { name: 'Baatu & Lyra' }).click();
  await page.getByLabel('Chai piyoge?').waitFor();
  await shot('14-stickers');
  let uploads = 0;
  page.on('request', (r) => r.url().includes('/v1/media') && r.method() === 'POST' && uploads++);
  const t0 = Date.now();
  await page.getByLabel('Chai piyoge?').click();
  await page.locator('.m.me').last().getByLabel('Sent').waitFor();
  const seen = Date.now() - t0;
  const stk = (await rakesh.next('msg', (e) => e.plain.md?.stk)).plain.md;
  console.log(`  tick after ${seen} ms, with them after ${Date.now() - t0} ms`);
  assert.deepEqual([stk.bs, stk.id, uploads], ['baatu_02.webp', undefined, 0]);
  await rakesh.send(me.id, { t: '', md: { type: 'image', stk: true, bs: 'motion_3_2.webp', name: 'sticker.webp', mime: 'image/webp' } });
  await page.locator('.m:not(.me) img.stk[src="/stickers/motion/motion_3_2.webp"]').waitFor();
  assert.equal(await page.locator('.m:not(.me) img.stk').evaluate((i) => i.decode().then(() => i.naturalWidth)), 256);
  await rakesh.send(me.id, { t: '', md: { type: 'image', stk: true, bs: '../../js/core.js' } });
  await wait(500);
  assert.equal(await page.locator('img[src*="core.js"]').count(), 0);
  await page.getByLabel('Emoji and stickers').click();

  step('Text: a tick at once, no clock while there is internet');
  await page.locator('textarea').fill('Turant');
  await page.evaluate(() => {
    window.clocks = 0;
    new MutationObserver(() => (window.clocks += document.querySelectorAll('.msgs [aria-label="Sending"]').length)).observe(document.body, { childList: true, subtree: true });
  });
  await page.keyboard.press('Enter');
  await rakesh.next('msg', (e) => e.plain.t === 'Turant');
  assert.equal(await page.evaluate(() => window.clocks), 0);

  step('A voice message');
  await page.getByLabel('Record a voice message').click();
  await text('Recording');
  await wait(1800);
  await page.locator('.write').getByLabel('Send').click();
  const v = (await rakesh.next('msg', (e) => e.plain.md?.type === 'voice')).plain.md;
  assert.ok(v.dur >= 1 && v.size > 500, JSON.stringify(v));
  await shot('07-chat');

  step('A group');
  await page.locator('.row', { hasText: 'Nukkad Team' }).click();
  await text('GST return file ho gaya');
  await page.locator('textarea').fill('Sabko badhai 🎉');
  await page.keyboard.press('Enter');
  rakesh.got = rakesh.got.filter((e) => e.type !== 'receipt');
  await rakesh.send(me.id, { t: 'Dekha?' });
  await rakesh.next('receipt', (e) => e.status === 'delivered');
  for (const p of [rakesh, neha]) {
    const e = await p.next('msg', (e) => e.group === group.id);
    assert.equal(e.plain.t, 'Sabko badhai 🎉');
    await p.call('POST', '/v1/receipts', { to: me.id, msgIds: [e.msgId], status: 'read', group: group.id });
  }
  await page.locator('.m.me', { hasText: 'badhai' }).getByLabel('Read').waitFor();
  await neha.send(null, { t: 'Party kab?' }, { group: group.id });
  await text('Party kab?');
  await shot('08-group');

  step('What must stay on the phone, stays there');
  await mummy.send(me.id, { t: 'Raaz ki baat' });
  await rakesh.send(me.id, { nsh: true }, { silent: true });
  await wait(1200);
  assert.equal(await page.getByText('Raaz ki baat').count(), 0);
  await page.locator('.row', { hasText: 'Rakesh' }).click();
  await text('Sharing is stopped in this chat');
  assert.equal(await page.getByText('Dukaan ki photo').count(), 0);
  await me.self({ k: 'chats', c: [chat(rakesh, 'Rakesh Bhai', undefined, { pinned: true })] });
  await page.locator('.pane header', { hasText: 'Rakesh Bhai' }).waitFor();
  await rakesh.send(me.id, { t: 'Ab phir se' });
  await text('Ab phir se');

  step('Closed and opened again: everything is still here, and what came meanwhile too');
  await wait(900);
  const db = await page.evaluate(async () => {
    const d = await new Promise((r) => (indexedDB.open('baatly').onsuccess = (e) => r(e.target.result)));
    const all = await new Promise((r) => (d.transaction('kv').objectStore('kv').getAll().onsuccess = (e) => r(e.target.result)));
    return all.map((x) => (x.c ? new TextDecoder().decode(x.c) : JSON.stringify(x) + Object.prototype.toString.call(x) + x.extractable)).join('|');
  });
  assert.ok(!db.includes('badhai') && !db.includes('Rakesh') && db.includes('CryptoKey') && db.includes('CryptoKeyfalse') || !db.includes('badhai') && db.includes('CryptoKey]false'), 'kept encrypted');
  await page.close();
  await neha.send(null, { t: 'Jab band tha' }, { group: group.id });
  const p2 = await ctx.newPage();
  p2.on('pageerror', (e) => errors.push(String(e)));
  p2.on('console', (m) => m.type() === 'warning' && errors.push(m.text()));
  await p2.goto(WEB);
  await p2.locator('.row.new', { hasText: 'Jab band tha' }).waitFor({ timeout: 15_000 });
  await p2.locator('.row', { hasText: 'Nukkad Team' }).click();
  await p2.getByText('Sabko badhai').first().waitFor();
  assert.equal(await p2.getByText('Party kab?').locator('visible=true').count(), 1);
  const p3 = await ctx.newPage();
  await p3.goto(WEB);
  await p3.getByText('BAATLY is open in another window').waitFor();
  await p3.getByRole('button', { name: 'Use here' }).click();
  await p3.locator('.row', { hasText: 'Nukkad Team' }).waitFor();
  await p2.getByText('BAATLY is open in another window').waitFor();
  await p2.close();

  step('Offline: it waits and goes out by itself');
  await p3.locator('.row', { hasText: 'Nukkad Team' }).click();
  await ctx.setOffline(true);
  await p3.locator('textarea').fill('Net nahi hai');
  await p3.keyboard.press('Enter');
  await p3.locator('.m.me', { hasText: 'Net nahi hai' }).getByLabel('Sending').waitFor();
  await wait(800);
  await ctx.setOffline(false);
  assert.equal((await rakesh.next('msg', (e) => e.group && e.plain.t === 'Net nahi hai', 45_000)).group, group.id);

  step('Logged out from the phone: nothing is left here');
  const s = (await me.call('GET', '/v1/me/sessions')).sessions.find((x) => x.kind === 'web');
  await me.call('DELETE', `/v1/me/sessions/${s.id}`);
  await p3.getByText('Logged out from your phone').waitFor({ timeout: 15_000 });
  await shot('09-out', p3);
  const left = await p3.evaluate(() => new Promise((r) => (indexedDB.open('baatly').onsuccess = (e) => (e.target.result.transaction('kv').objectStore('kv').count().onsuccess = (x) => r(x.target.result)))));
  assert.equal(left, 0);

  step('Log in with the phone number, without staying');
  await p3.getByLabel('Stay logged in on this browser').uncheck();
  await p3.getByRole('button', { name: 'Log in with phone number' }).click();
  await shot('10-number', p3);
  await p3.getByLabel('Phone number').fill(me.number);
  await p3.getByRole('button', { name: 'Next' }).click();
  await p3.getByText('Enter this code on your phone').waitFor();
  await shot('11-code', p3);
  const code = (await p3.locator('.code8 b').allTextContents()).join('');
  await assert.rejects(me.byCode('AAAAAAAA'), /wrong code/);
  await me.byCode(code);
  await me.history(0, 1, { v: 1, rr: false, people: {}, chats: [chat(rakesh, 'Rakesh', [M('z1', 'Naya login', false, 1)], { unread: 1 })] });
  await p3.locator('.row', { hasText: 'Naya login' }).waitFor();
  const c = (await ctx.cookies()).find((x) => x.name === '__Host-baatly');
  assert.deepEqual([c.httpOnly, c.secure, c.sameSite, c.expires], [true, true, 'Strict', -1]);
  rakesh.got.length = 0;
  await p3.locator('.row', { hasText: 'Rakesh' }).click();
  await wait(1200);
  assert.equal(rakesh.got.some((e) => e.type === 'receipt'), false, 'read receipts are off');
  await p3.reload();
  await p3.locator('.row', { hasText: 'Naya login' }).waitFor();
  const dark = await browser.newContext({ colorScheme: 'dark', viewport: { width: 1280, height: 800 } });
  const pd = await dark.newPage();
  await pd.goto(WEB);
  await pd.locator('.tile svg.code path').waitFor();
  await shot('12-dark', pd);
  const phone = await browser.newContext({ viewport: { width: 390, height: 844 } });
  const pp = await phone.newPage();
  await pp.goto(WEB);
  await pp.locator('.tile svg.code path').waitFor();
  assert.equal(await pp.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
  await shot('13-narrow', pp);

  step('Log out here');
  await p3.getByLabel('Menu').click();
  await p3.getByRole('menuitem', { name: 'Log out' }).click();
  await p3.getByRole('button', { name: 'Log out' }).click();
  await p3.getByText('Scan to log in').waitFor();
  await me.next('web_gone');
  assert.equal((await ctx.cookies()).some((x) => x.name === '__Host-baatly'), false);

  step('Other sites get nothing');
  for (const headers of [{ origin: 'https://evil.example' }, { origin: WEB, 'sec-fetch-site': 'cross-site' }]) assert.equal((await fetch(`${WEB}/v1/web/link`, { method: 'POST', headers, body: '{}' })).status, 403);
  assert.deepEqual(errors, []);
  console.log('All good');
} catch (e) {
  const p = ctx.pages().at(-1);
  if (SHOTS && p) await p.screenshot({ path: `${SHOTS}/zz-failed.png` }).catch(() => {});
  console.error(e, errors);
  process.exitCode = 1;
}
await browser.close();
for (const p of [me, rakesh, neha, mummy]) p.close();
