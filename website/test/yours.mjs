// Writing to myself, a group's invite link, and a new contact for the phone.
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';
import { mkdirSync } from 'node:fs';
import { Phone, wait } from './phone.mjs';

const { chromium } = createRequire(import.meta.url)('playwright');
const WEB = 'http://localhost:8797', SHOTS = process.env.SHOTS;
if (SHOTS) mkdirSync(SHOTS, { recursive: true });
const n = String(Date.now()).slice(-6), step = (t) => console.log('•', t);
const [me, neha, gupta] = [await Phone.login(`92${n}01`, 'Suraj'), await Phone.login(`92${n}02`, 'Neha'), await Phone.login(`92${n}03`, 'G Stores')];
const { group } = await me.call('POST', '/v1/groups', { name: 'Nukkad Team', members: [neha.id] });
const JPG = '/9j/4AAQSkZJRgABAQEASABIAAD/2wBDAP//////////////////////////////////////////////////////////////////////////////////////wAALCAABAAEBAREA/8QAFAABAAAAAAAAAAAAAAAAAAAACf/EABQQAQAAAAAAAAAAAAAAAAAAAAD/2gAIAQEAAD8AVN//2Q==';
for (const p of [me, neha]) await p.call('PUT', '/v1/me/photo', { photo: JPG });
await me.call('POST', '/v1/contacts/match', { numbers: [`+9192${n}02`] });
const browser = await chromium.launch(), ctx = await browser.newContext({ viewport: { width: 1280, height: 800 }, permissions: ['clipboard-read', 'clipboard-write'] });
const page = await ctx.newPage(), errors = [];
page.on('console', (m) => /error|warning/.test(m.type()) && !/40[0149]|Failed to load resource/.test(m.text()) && errors.push(m.text()));
page.on('pageerror', (e) => errors.push(e.stack));
const shot = (name) => SHOTS && page.screenshot({ path: `${SHOTS}/${name}.png` });
const btn = (name) => page.getByRole('button', { name, exact: true }), out = async (ok) => (await me.next('self', (e) => ok(e.plain))).plain;

try {
  const links = [];
  page.on('response', async (r) => r.url().endsWith('/v1/web/link') && links.push({ ...(await r.json()), pub: JSON.parse(r.request().postData()).pub }));
  await page.goto(WEB);
  while (!links.length) await wait(50);
  await me.approve(links[0].id, links[0].pub);
  const now = Date.now();
  await me.history(0, 1, { v: 1, me: { id: me.id, name: 'Suraj' }, rr: true, people: { [neha.id]: 'Neha' }, chats: [
    { id: 'notes', name: 'Suraj (You)', initials: 'S', color: 2, about: 'Message yourself', peer: me.id, pinned: true, dis: 0, msgs: [{ id: 'n1', t: 'Rent agreement', me: true, s: 3, at: now - 9000 }, { id: 'n2', t: '', me: true, s: 3, at: now - 8000, k: 3, md: { type: 'doc', name: 'old.pdf' } }] },
    { id: neha.id, name: 'Neha', initials: 'N', color: 1, peer: neha.id, msgs: [{ id: 'd1', t: 'Kal milte hain', me: true, s: 2, at: now - 9500 }] },
    { id: 'g_' + group.id, gid: group.id, group: true, name: 'Nukkad Team', initials: 'NT', color: 4, mem: [me.id, neha.id], adm: [me.id], sm: 'all', msgs: [{ id: 'g1', t: 'GST ho gaya', me: false, at: now - 1000, f: neha.id }] },
  ] });

  step('Photos, though the phone sends none; a new one at once; the read tick is blue');
  const pic = (who) => page.locator('.row', { hasText: who }).locator('.av img');
  await pic('Suraj (You)').waitFor();
  await pic('Neha').first().waitFor();
  const old = await pic('Kal milte').getAttribute('src');
  await neha.call('PUT', '/v1/me/photo', { photo: JPG });
  for (const end = Date.now() + 8000; (await pic('Kal milte').getAttribute('src').catch(() => old)) === old; await wait(100)) assert(Date.now() < end, 'no new photo');
  await neha.call('POST', '/v1/receipts', { to: me.id, msgIds: ['d1'], status: 'read' });
  await page.locator('.row', { hasText: 'Kal milte' }).click();
  await page.locator('.me footer .read').waitFor();
  assert.equal(await page.locator('.me footer .read').evaluate((e) => getComputedStyle(e).color), 'rgb(79, 195, 255)');
  await shot('83-seen');

  step('To myself: words, a photo, an edit; my phone gets each, nobody else anything');
  await page.locator('.row', { hasText: 'Suraj (You)' }).click();
  await page.getByText('Message yourself').first().waitFor();
  assert.deepEqual([await btn('Video call').count(), await btn('Voice call').count()], [0, 0]);
  const box = page.getByLabel('Message to Suraj (You)');
  await box.fill('Kal 11 baje bank jaana hai');
  await box.press('Enter');
  const x = await out((p) => p.k === 'out');
  assert.deepEqual([x.u, x.p.t], [me.id, 'Kal 11 baje bank jaana hai']);
  await page.locator('.m.me', { hasText: 'bank jaana' }).locator('svg').first().waitFor();
  await page.locator('input[type=file]').setInputFiles({ name: 'bill.pdf', mimeType: 'application/pdf', buffer: Buffer.from('%PDF bill') });
  await page.locator('dialog').getByRole('button', { name: 'Send', exact: true }).click();
  const f = await out((p) => p.k === 'out' && p.p.md);
  assert.deepEqual([f.p.md.name, typeof f.p.md.id], ['bill.pdf', 'string']);
  await me.self({ k: 'out', id: 'fromphone1', u: me.id, p: { t: 'Phone se likha', ts: Date.now() } });
  await page.locator('.m.me', { hasText: 'Phone se likha' }).waitFor();
  assert.equal(await page.locator('.list1 .list .row', { hasText: 'Suraj' }).count(), 1);
  await page.locator('.doc, .m', { hasText: 'old.pdf' }).first().locator('button').first().click();
  await page.locator('#toast', { hasText: 'only on your phone' }).waitFor();
  await btn('Chat options').click();
  for (const t of ['Block', 'Report', 'Delete chat', 'Send call link']) assert.equal(await page.getByRole('menuitem', { name: t, exact: true }).count(), 0, t);
  await page.getByRole('menuitem', { name: 'Contact info' }).click();
  await page.locator('.info').getByText('Chat theme').waitFor();
  assert.equal(await page.locator('.info').getByText(/Block|Report|Delete chat/).count(), 0);
  await shot('80-self');

  step('The link of a group: copied, sent, reset');
  await page.locator('.row', { hasText: 'Nukkad Team' }).click();
  await page.locator('.hd').click();
  await page.getByRole('button', { name: /^Invite link/ }).click();
  const url = await page.locator('.url').textContent();
  assert.match(url, /^baatly-api\.baatly\.workers\.dev\/j\/[\w-]+$/);
  await shot('81-link');
  await btn('Copy link').click();
  await btn('Copied').waitFor();
  assert.equal(await page.evaluate(() => navigator.clipboard.readText()), `https://${url}`);
  const code = url.split('/').pop();
  assert.equal((await gupta.call('GET', `/v1/join/${code}`)).group.name, 'Nukkad Team');
  await btn('Send in chat').click();
  await page.locator('dialog').last().locator('.row', { hasText: 'Neha' }).click();
  assert.match((await neha.next('msg')).plain.t, /^Join "Nukkad Team" on BAATLY: https:/);
  await btn('Reset link').click();
  await btn('Reset').click();
  await page.waitForFunction((was) => document.querySelector('.url').textContent !== was, url);
  await assert.rejects(gupta.call('GET', `/v1/join/${code}`), { status: 410 });
  await gupta.call('GET', `/v1/join/${(await page.locator('.url').textContent()).split('/').pop()}`);
  await btn('Done').click();

  step('A new contact: into the phone book, and a chat if they are on BAATLY');
  const add = async (name, num, keep = true) => {
    await btn('New chat').click();
    await page.getByRole('button', { name: 'New contact' }).click();
    await page.getByLabel('Name', { exact: true }).fill(name);
    await page.getByLabel('Phone number', { exact: true }).fill(num);
    if (!keep) await page.getByRole('switch').last().uncheck();
    if (name === 'Gupta Stores') await shot('82-contact');
    await btn('Save').click();
  };
  await add('Gupta Stores', gupta.number);
  const saved = await out((p) => p.a === 'contact');
  assert.deepEqual(saved.v, { name: 'Gupta Stores', phone: `+91${gupta.number}` });
  await page.locator('.hd', { hasText: 'Gupta Stores' }).waitFor();
  await me.self({ k: 'saved', n: 'Gupta Stores', ok: true });
  await page.locator('#toast', { hasText: 'Gupta Stores is saved on your phone' }).waitFor();
  await add('Sharma ji', '98123' + n.slice(1));
  assert.equal((await out((p) => p.a === 'contact')).v.name, 'Sharma ji');
  await page.locator('#toast', { hasText: "isn't on BAATLY yet" }).waitFor();
  await btn('New chat').click();
  await page.locator('dialog .row', { hasText: 'Message yourself' }).click();
  await page.locator('.hd', { hasText: 'Suraj (You)' }).waitFor();

  await wait(300);
  assert.ok(!neha.got.some((e) => e.type === 'self' || (e.type === 'msg' && /bank/.test(e.plain?.t ?? ''))));
  assert.deepEqual(errors, []);
  console.log('All good');
} catch (e) {
  console.log(e.stack ?? e, errors);
  await shot('zz-yours');
  process.exitCode = 1;
}
await browser.close();
[me, neha, gupta].forEach((x) => x.close());
