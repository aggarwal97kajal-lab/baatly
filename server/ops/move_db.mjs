// Copies every row of one D1 database into another, then compares all of it.
// node ops/move_db.mjs <old id> <new id>. Prints table names and counts only, never a row.
import { createHash } from 'node:crypto';
const [, , OLD, NEW] = process.argv;
const { CLOUDFLARE_ACCOUNT_ID: acc, CLOUDFLARE_API_TOKEN: token } = process.env;
if (!OLD || !NEW || OLD === NEW) throw new Error('two different databases, please');

async function q(db, body) {
  for (let i = 0; ; i++) {
    const r = await fetch(`https://api.cloudflare.com/client/v4/accounts/${acc}/d1/database/${db}/query`, {
      method: 'POST',
      headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
      body: JSON.stringify(body),
    });
    const j = await r.json().catch(() => ({}));
    if (r.ok && j.success) return j.result;
    if (i === 4 || (r.status < 500 && r.status !== 429)) throw new Error(`HTTP ${r.status}: ${JSON.stringify(j.errors ?? '').slice(0, 300)}`);
    await new Promise((x) => setTimeout(x, 1000 * 2 ** i));
  }
}
const rows = async (db, sql, params = []) => (await q(db, { sql, params }))[0].results;
const name = (x) => `"${x.replace(/"/g, '""')}"`;

const tables = async (db) =>
  (await rows(db, "SELECT name FROM sqlite_master WHERE type = 'table'")).map((x) => x.name).filter((x) => !/^(sqlite_|_cf_|d1_migrations)/.test(x)).sort((a, b) => (b === 'users') - (a === 'users') || a.localeCompare(b));
const columns = async (db, t) => (await rows(db, `SELECT name FROM pragma_table_info('${t}')`)).map((x) => x.name);

/** All rows in order, a few at a time (some hold a photo). */
async function* read(db, t, cols) {
  for (let after = 0, n = 40; ; ) {
    const r = await rows(db, `SELECT rowid AS _r, ${cols.map(name).join(', ')} FROM ${name(t)} WHERE rowid > ? ORDER BY rowid LIMIT ${n}`, [after]);
    if (!r.length) return;
    yield r;
    after = r.at(-1)._r;
    n = JSON.stringify(r).length > 3e6 ? 5 : 40;
  }
}

const list = await tables(OLD);
const there = await tables(NEW);
if (list.join() !== there.join()) throw new Error(`the tables differ: ${list} / ${there}`);
for (const t of [...list].reverse()) await rows(NEW, `DELETE FROM ${name(t)}`);

const start = Date.now();
let bad = 0;
for (const t of list) {
  const [cols, now] = [await columns(OLD, t), await columns(NEW, t)];
  if (cols.join() !== now.join()) throw new Error(`the columns of ${t} differ`);
  const sql = `INSERT INTO ${name(t)} (rowid, ${cols.map(name).join(', ')}) VALUES (${['?', ...cols.map(() => '?')].join(',')})`;
  const digest = (h, r) => h.update(JSON.stringify([r._r, ...cols.map((c) => r[c])]) + '\n');
  const a = createHash('sha256'), b = createHash('sha256');
  let n = 0, m = 0;
  for await (const part of read(OLD, t, cols)) {
    part.forEach((r) => digest(a, r));
    n += part.length;
    let batch = [], size = 0;
    const send = async () => {
      if (batch.length) await q(NEW, { batch });
      [batch, size] = [[], 0];
    };
    for (const r of part) {
      const params = [r._r, ...cols.map((c) => r[c])];
      batch.push({ sql, params });
      size += JSON.stringify(params).length;
      if (size > 1.5e6) await send();
    }
    await send();
  }
  for await (const part of read(NEW, t, cols)) {
    part.forEach((r) => digest(b, r));
    m += part.length;
  }
  const same = n === m && a.digest('hex') === b.digest('hex');
  if (!same) bad++;
  console.log(`${same ? 'same     ' : 'DIFFERENT'} ${t}: ${n} -> ${m}`);
}
console.log(`${list.length} tables in ${Math.round((Date.now() - start) / 1000)} s`);
if (bad) throw new Error(`${bad} tables differ`);
