// Stories, channels and communities in the browser, with phones on the other side.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { mkdirSync } from 'node:fs';
import * as C from '../public/js/crypto.js';
import { Phone, wait } from './phone.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');
const WEB = 'http://localhost:8797', SHOTS = process.env.SHOTS;
if (SHOTS) mkdirSync(SHOTS, { recursive: true });
const n = String(Date.now()).slice(-6), step = (t) => console.log('•', t);
const [me, shi, rak, mum, out] = [await Phone.login(`94${n}01`, 'Suraj'), await Phone.login(`94${n}02`, 'Shivani'), await Phone.login(`94${n}03`, 'Rakesh'), await Phone.login(`94${n}04`, 'Mummy'), await Phone.login(`94${n}05`, 'Stranger')];
const browser = await chromium.launch();
const page = await (await browser.newContext({ viewport: { width: 1360, height: 840 } })).newPage(), errors = [];
page.on('console', (m) => /error|warning/.test(m.type()) && !/40[0349]|Failed to load resource/.test(m.text()) && errors.push(m.text()));
page.on('pageerror', (e) => errors.push(String(e)));
const shot = (name) => SHOTS && page.screenshot({ path: `${SHOTS}/${name}.png` });
const btn = (name, o) => page.getByRole('button', { name, exact: true, ...o }), dlg = page.locator('dialog').last();
const until = async (f, what) => { for (let i = 0; i < 120; i++, await wait(100)) if (await Promise.resolve(f()).catch(() => false)) return; throw new Error(`not in time: ${what}`); };
/** A story the way the phone app makes one. */
const post = async (who, to, p, x = {}) => {
  const { key, blob } = await C.lock(new TextEncoder().encode(JSON.stringify(p))), k = { k: C.b64(key) }, keys = { [who.id]: await C.seal(who.me, k, who.me.pub) };
  for (const v of to) keys[v.id] = await C.seal(who.me, k, v.me.pub);
  return (await who.call('POST', '/v1/status', { body: C.b64(blob), keys, ...x })).id;
};
const read = async (who, id, from) => {
  const x = [...(await who.call('GET', '/v1/status/feed')).statuses].find((s) => s.id === id);
  if (!x) return null;
  const { k } = await C.open(who.me, x.sealed, from.me.pub);
  return JSON.parse(new TextDecoder().decode(await C.unlock(C.unb64((await who.call('GET', `/v1/status/${id}/body`)).body), C.unb64(k))));
};

try {
  const s1 = await post(shi, [me, rak], { type: 'text', text: 'Pahadon mein subah', bg: 0xff1f7a5c });
  await post(mum, [me], { type: 'text', text: 'Raaz ka status', bg: 0xff2a211c });
  const links = [];
  page.on('response', async (r) => r.url().endsWith('/v1/web/link') && links.push({ ...(await r.json()), pub: JSON.parse(r.request().postData()).pub }));
  await page.goto(WEB);
  while (!links.length) await wait(50);
  await me.approve(links[0].id, links[0].pub);
  const { group } = await me.call('POST', '/v1/groups', { name: 'Block A', members: [shi.id, rak.id] });
  const chat = (p, name, x = {}) => ({ id: p.id, name, initials: name[0], color: 2, about: '', peer: p.id, dis: 0, msgs: [{ id: 'x' + name, t: 'Hi', me: false, at: Date.now() - 60_000 }], ...x });
  await me.history(0, 1, { v: 1, me: { id: me.id, name: 'Suraj' }, rr: true, people: { [shi.id]: 'Shivani', [rak.id]: 'Rakesh' }, chats: [chat(shi, 'Shivani'), chat(rak, 'Rakesh'), { id: mum.id, hide: 1, peer: mum.id }, { id: 'g_' + group.id, gid: group.id, group: true, name: 'Block A', initials: 'BA', color: 3, mem: [me.id, shi.id, rak.id], adm: [me.id], sm: 'all', msgs: [{ id: 'ga', t: 'Lift theek ho gayi', me: false, f: shi.id, at: Date.now() - 90_000 }] }] });
  await page.locator('.row', { hasText: 'Shivani' }).first().waitFor();

  step('A dot for a new story; a locked chat stays unnamed');
  await page.locator('button[data-tab=status] .dot:not([hidden])').waitFor();
  await btn('Status').click();
  await page.locator('.side:not(.list1) .row', { hasText: 'Shivani' }).waitFor();
  assert.equal(await page.getByText('Mummy').count(), 0);
  assert.equal(await page.locator('.side:not(.list1) .row').count(), 2);
  await page.locator('button[data-tab=status] .dot').waitFor({ state: 'hidden' });
  await shot('60-status');

  step('Watching, liking, answering');
  await page.locator('.side:not(.list1) .row', { hasText: 'Shivani' }).click();
  await page.getByText('Pahadon mein subah').waitFor();
  assert.equal(await page.locator('.story').evaluate((e) => getComputedStyle(e).backgroundColor), 'rgb(31, 122, 92)');
  await shot('61-story');
  assert.equal(await page.locator('dialog.watch').getByText('undefined').count(), 0);
  assert.equal((await shi.next('status_view', (e) => e.viewer === me.id && e.liked === undefined)).statusId, s1);
  await btn('Like').click();
  await shi.next('status_view', (e) => e.liked === 1);
  await page.getByLabel('Reply', { exact: true }).fill('Kitna sundar');
  await wait(1500);
  assert.ok(Number.parseFloat(await page.locator('.bars b').first().evaluate((e) => e.style.width)) < 60, 'it waits while I write');
  await page.keyboard.press('Enter');
  const re = (await shi.next('msg')).plain;
  assert.deepEqual([re.t, re.md.sr.id, re.md.sr.t, re.md.sr.bg], ['Kitna sundar', s1, 'Pahadon mein subah', 0xff1f7a5c]);
  await page.locator('dialog.watch').getByLabel('Close').click();
  await page.getByText('Viewed').waitFor();

  step('Mine: only for the people the phone named');
  await btn('Text status').click();
  await dlg.getByLabel('Status').fill('Office mein busy');
  await btn('Colour 4').click();
  await btn('Share').click();
  await page.getByText('Open BAATLY on your phone once').waitFor();
  await me.self({ k: 'aud', ids: [shi.id, me.id], share: false, hid: [rak.id] });
  await wait(800);
  await btn('Share').click();
  await page.getByText('Shared with 1 person').waitFor();
  const st1 = (await shi.next('status', (e) => e.from === me.id && !e.deleted)).id;
  assert.deepEqual(await read(shi, st1, me), { type: 'text', text: 'Office mein busy', bg: 0xff2b4fb8 });
  assert.equal(await read(rak, st1, me), null);
  assert.equal((await me.next('status', (e) => e.from === me.id)).id, st1, 'my phone hears of it');
  assert.equal((await shi.call('GET', '/v1/status/feed')).statuses.find((x) => x.id === st1).allow_share, 0);
  // Hidden on the phone: not here either.
  await post(rak, [me], { type: 'text', text: 'Chhupa hua', bg: 0xff2a211c });
  await wait(1500);
  assert.equal(await page.locator('.side:not(.list1) .row', { hasText: 'Rakesh' }).count(), 0);

  step('A photo: made small, without where it was taken');
  const jpg = Buffer.from(await page.evaluate(() => { const k = document.createElement('canvas'); k.width = 3000; k.height = 2000; const x = k.getContext('2d'); x.fillStyle = '#1f7a5c'; x.fillRect(0, 0, 3000, 2000); return k.toDataURL('image/jpeg', 0.9).split(',')[1]; }), 'base64');
  const pick = page.waitForEvent('filechooser');
  await btn('Photo status').click();
  await (await pick).setFiles({ name: 'a.jpg', mimeType: 'image/jpeg', buffer: jpg });
  await page.getByLabel('Caption').fill('Dukaan');
  await shot('62-photo');
  await btn('Share').click();
  const st2 = (await shi.next('status', (e) => e.from === me.id && !e.deleted)).id, ph = await read(shi, st2, me);
  assert.deepEqual([ph.type, ph.caption, Buffer.from(ph.img, 'base64').subarray(0, 2).toString('hex')], ['photo', 'Dukaan', 'ffd8']);
  await shi.call('POST', `/v1/status/${st2}/view`, {});
  await shi.call('POST', `/v1/status/${st2}/like`, { on: true });
  await page.locator('dialog').waitFor({ state: 'detached' });
  await page.getByText('seen by 1').waitFor();
  await page.locator('.side:not(.list1) .row', { hasText: 'My status' }).click();
  await btn('Next').click();
  await page.locator('.story img').waitFor();
  assert.equal(await page.locator('.cap').textContent(), 'Dukaan');
  await page.locator('.eyes').click();
  await page.getByText('Seen by 1 person').waitFor();
  await btn('OK').click();
  await page.locator('dialog.watch').getByLabel('Delete').click();
  await btn('Delete').last().click();
  await shi.next('status', (e) => e.deleted && e.id === st2);
  await page.locator('dialog.watch').getByLabel('Close').click();

  step('Channels: find, follow, read, react');
  const { channel: ch } = await out.call('POST', '/v1/channels', { name: `Walk-in jobs ${n}`, description: 'Naukri' });
  await out.call('POST', `/v1/channels/${ch.id}/posts`, { text: 'Noida mein 40 jagah\nhttps://example.com/job' });
  await btn('Channels').click();
  await page.getByPlaceholder('Find channels').fill(n);
  await page.locator('.side:not(.list1) .row', { hasText: ch.name }).getByRole('button', { name: 'Follow' }).click();
  await until(async () => (await me.call('GET', '/v1/channels/mine')).channels.some((x) => x.id === ch.id), 'followed');
  await page.getByPlaceholder('Find channels').fill('');
  await page.locator('.side:not(.list1) .row', { hasText: ch.name }).click();
  await page.locator('.page a[href="https://example.com/job"]').waitFor();
  assert.equal(await page.locator('.page textarea').count(), 0, 'only its owner writes');
  await page.locator('.page .m').hover();
  await page.getByLabel('Post options').click();
  await page.getByLabel('React 👍').click();
  await until(async () => (await out.call('GET', `/v1/channels/${ch.id}`)).posts[0].reactions[0]?.e === '👍', 'the reaction');
  await page.locator('.page .rxs', { hasText: '👍 1' }).waitFor();
  await shot('63-channel');
  await out.call('POST', `/v1/channels/${ch.id}/posts`, { text: 'Nayi post abhi' });
  await page.locator('.page').getByText('Nayi post abhi').waitFor();

  step('A channel of my own, with a photo');
  await btn('Create channel').first().click();
  await page.getByLabel('Channel name').fill(`Mera channel ${n}`);
  await btn('Create').click();
  await page.locator('.page').getByText('Write your first post below.').waitFor();
  const pick2 = page.waitForEvent('filechooser');
  await btn('Add a photo').click();
  await (await pick2).setFiles({ name: 'b.jpg', mimeType: 'image/jpeg', buffer: jpg });
  await page.locator('.page textarea').fill('Pehli post');
  await btn('Post').click();
  await page.locator('.page .pic img[src^="blob:"]').waitFor();
  const own = (await me.call('GET', '/v1/channels/mine')).channels.find((x) => x.mine), first = (await rak.call('GET', `/v1/channels/${own.id}`)).posts[0];
  assert.deepEqual([first.text, first.media.type, typeof first.media.k], ['Pehli post', 'image', 'string']);
  const img = Buffer.from(await (await fetch(`http://127.0.0.1:8799/v1/media/${first.media.id}`, { headers: { authorization: `Bearer ${rak.token}` } })).arrayBuffer());
  assert.ok((await C.unlock(img, C.unb64(first.media.k))).byteLength > 100, 'followers can open it');
  await shot('64-mine');
  await btn('Channel options').click();
  await page.getByRole('menuitem', { name: 'Delete channel' }).click();
  await btn('Delete').click();
  await until(async () => !(await me.call('GET', '/v1/channels/mine')).channels.some((x) => x.mine), 'gone');

  step('A community from my groups');
  await btn('Community').click();
  await btn('New community').click();
  await page.getByLabel('Community name').fill('Green Heights');
  await page.locator('dialog .row', { hasText: 'Block A' }).click();
  await btn('Create').click();
  await page.locator('.hd', { hasText: 'Green Heights' }).waitFor();
  await page.locator('.side:not(.list1) .sub', { hasText: 'Announcements' }).waitFor();
  await page.locator('.pane textarea').fill('Water supply 6 se 8 baje');
  await page.keyboard.press('Enter');
  assert.equal((await rak.next('msg', (e) => e.group)).plain.t, 'Water supply 6 se 8 baje');
  await page.locator('.side:not(.list1) .sub', { hasText: 'Block A' }).click();
  await page.locator('.hd', { hasText: 'Block A' }).waitFor();
  await shot('65-community');
  // Someone else's community: a group in it where I'm not yet.
  const g1 = (await shi.call('POST', '/v1/groups', { name: 'Office floor', members: [me.id] })).group, g2 = (await shi.call('POST', '/v1/groups', { name: 'Parking', members: [rak.id] })).group;
  await shi.call('POST', '/v1/communities', { name: 'Tower B', groups: [g1.id, g2.id] });
  await btn('Chats').click();
  await btn('Community').click();
  await page.locator('.side:not(.list1) .sub', { hasText: 'Parking' }).getByRole('button', { name: 'Join' }).click();
  await page.locator('.hd', { hasText: 'Parking' }).waitFor();
  assert.ok((await shi.call('GET', `/v1/groups/${g2.id}`)).group.members.some((x) => x.id === me.id));

  await page.setViewportSize({ width: 400, height: 800 });
  await btn('Status').click().catch(() => {});
  await wait(400);
  assert.equal(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true);
  await shot('66-narrow');
  assert.deepEqual(errors, []);
  console.log('All good');
} catch (e) {
  if (SHOTS) await page.screenshot({ path: `${SHOTS}/zz-failed.png` }).catch(() => {});
  console.error(e, errors);
  process.exitCode = 1;
}
await browser.close();
for (const p of [me, shi, rak, mum, out]) p.close();
