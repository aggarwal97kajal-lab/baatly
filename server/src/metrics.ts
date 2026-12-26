import { log } from './log';
import type { Env } from './util';

const HOUR = 3600_000;
export const BUCKETS = [10, 25, 50, 75, 100, 150, 200, 300, 400, 500, 750, 1000, 1500, 2000, 3000, 5000, 10_000, 60_000];
/** Alert when an hour is worse than this. */
const SLOW_P95_MS = 1000;
const MAX_ERROR_RATE = 0.02;
const MIN_REQUESTS = 30;

/** '/v1/users/AbC123…/photo' → 'GET /v1/users/:id/photo': few names, and no ids in the numbers. */
export function routeOf(method: string, path: string): string {
  if (path.startsWith('/v1/maps/')) return `${method} /v1/maps/*`;
  const parts = path.split('/').map((x) => (/^[a-z][a-z-]{0,20}$/.test(x) || x === '' || x === 'v1' ? x : ':id'));
  return `${method} ${parts.slice(0, 7).join('/')}`;
}

type Cell = { hour: number; route: string; bucket: number; n: number; errors: number };
const pending = new Map<string, Cell>();
let flushing = false;

/** Counts one request. Written to the database a little later, many at a time. */
export function record(env: Env, later: (p: Promise<unknown>) => void, route: string, ms: number, status: number) {
  const hour = Math.floor(Date.now() / HOUR);
  const bucket = BUCKETS.find((b) => ms <= b) ?? BUCKETS[BUCKETS.length - 1];
  const k = `${hour}|${route}|${bucket}`;
  const c = pending.get(k) ?? { hour, route, bucket, n: 0, errors: 0 };
  c.n++;
  if (status >= 500) c.errors++;
  pending.set(k, c);
  if (flushing) return;
  flushing = true;
  later(
    (async () => {
      await new Promise((r) => setTimeout(r, 5000));
      flushing = false;
      const cells = [...pending.values()];
      pending.clear();
      for (let i = 0; i < cells.length; i += 50) {
        await env.DB.batch(
          cells.slice(i, i + 50).map((x) =>
            env.DB.prepare(
              'INSERT INTO api_latency (hour, route, bucket, n, errors) VALUES (?,?,?,?,?) ON CONFLICT(hour, route, bucket) DO UPDATE SET n = n + excluded.n, errors = errors + excluded.errors',
            ).bind(x.hour, x.route, x.bucket, x.n, x.errors),
          ),
        );
      }
    })().catch((err) => {
      flushing = false;
      log.error('metrics flush failed', { err });
    }),
  );
}

/** Percentile from a histogram, evenly spread inside the bucket it falls in. */
export function percentile(cells: { bucket: number; n: number }[], q: number): number | null {
  const by = new Map<number, number>();
  for (const c of cells) by.set(c.bucket, (by.get(c.bucket) ?? 0) + c.n);
  const total = [...by.values()].reduce((a, b) => a + b, 0);
  if (!total) return null;
  const want = total * q;
  let seen = 0;
  for (const [i, b] of BUCKETS.entries()) {
    const n = by.get(b) ?? 0;
    if (n && seen + n >= want) {
      const low = i ? BUCKETS[i - 1] : 0;
      return Math.round(low + ((want - seen) / n) * (b - low));
    }
    seen += n;
  }
  return BUCKETS[BUCKETS.length - 1];
}

/** File and map transfers depend on their size and the phone's network, so they'd hide the API's own speed. */
const isApi = (route: string) => !/ \/v1\/(media|maps)(\/|$)/.test(route);

export async function summary(env: Env, hours: number) {
  const from = Math.floor(Date.now() / HOUR) - hours + 1;
  const r = await env.DB.prepare('SELECT hour, route, bucket, n, errors FROM api_latency WHERE hour >= ?').bind(from).all<Cell>();
  const stats = (cells: Cell[]) => ({
    n: cells.reduce((a, c) => a + c.n, 0),
    errors: cells.reduce((a, c) => a + c.errors, 0),
    p50: percentile(cells, 0.5),
    p95: percentile(cells, 0.95),
    p99: percentile(cells, 0.99),
  });
  const group = <K>(key: (c: Cell) => K, cells: Cell[]) => {
    const m = new Map<K, Cell[]>();
    for (const c of cells) m.set(key(c), [...(m.get(key(c)) ?? []), c]);
    return m;
  };
  const api = r.results.filter((c) => isApi(c.route));
  return {
    hours,
    all: stats(api),
    routes: [...group((c) => c.route, r.results)].map(([route, c]) => ({ route, ...stats(c) })).sort((a, b) => (b.p95 ?? 0) - (a.p95 ?? 0)),
    byHour: [...group((c) => c.hour, api)].map(([hour, c]) => ({ at: hour * HOUR, ...stats(c) })).sort((a, b) => a.at - b.at),
  };
}

/** Hourly: was the last full hour too slow, or failing? Returns the warning, if any. */
export async function checkHealth(env: Env): Promise<string | null> {
  const hour = Math.floor(Date.now() / HOUR);
  await env.DB.prepare('DELETE FROM api_latency WHERE hour < ?').bind(hour - 24 * 30).run();
  const cells = (await env.DB.prepare('SELECT hour, route, bucket, n, errors FROM api_latency WHERE hour = ?').bind(hour - 1).all<Cell>()).results.filter((c) => isApi(c.route));
  const n = cells.reduce((a, c) => a + c.n, 0);
  const errors = cells.reduce((a, c) => a + c.errors, 0);
  const p95 = percentile(cells, 0.95);
  log.info('hourly health', { n, errors, p95 });
  if (n < MIN_REQUESTS) return null; // one slow request of three says nothing
  if (errors / n > MAX_ERROR_RATE) return `${errors} of ${n} requests failed in the last hour`;
  if ((p95 ?? 0) > SLOW_P95_MS) return `The API is slow: p95 was ${p95} ms in the last hour (limit ${SLOW_P95_MS} ms)`;
  return null;
}
