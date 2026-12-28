import { push } from './chat';
import { notify } from './fcm';
import { log } from './log';
import { Env, randomId } from './util';

/**
 * Work that doesn't have to finish before we answer the phone: kept on disk, done in the
 * background, and tried again when it fails. The queue is split over SHARDS Durable
 * Objects, so many people sending at once don't wait for each other.
 */
export type Job =
  /** Push notifications of one message. `ev`: skip who already has it (their copy is gone from the inbox). */
  | { t: 'notify'; /** They aren't connected: nothing to check the first time. */ sure?: boolean; body: string; data: Record<string, string>; to: { user: string; title: string; ev?: string; body?: string; data?: Record<string, string>; tokens?: string[] }[] }
  /** Tell these phones something, if they are connected. */
  | { t: 'live'; users: string[]; event: Record<string, unknown> }
  /** Tell everyone who follows a channel, page by page. */
  | { t: 'channel'; channel: string; skip: string; after: string };

export const SHARDS = 16;
const CHUNK = 20;
export const MAX_TRIES = 6;

export async function enqueue(env: Env, jobs: Job[], delayMs = 0) {
  // Small pieces: each stays well inside what one run may do, and only what failed is repeated.
  const small: Job[] = jobs.flatMap((j): Job[] => {
    if (j.t === 'notify') return chunks(j.to, CHUNK).map((to) => ({ ...j, to }));
    if (j.t === 'live') return chunks(j.users, 40).map((users) => ({ ...j, users }));
    return [j];
  });
  if (!small.length) return;
  const shard = crypto.getRandomValues(new Uint8Array(1))[0] % SHARDS;
  const r = await env.HUB.get(env.HUB.idFromName(`jobs:${shard}`)).fetch('https://hub/jobs', { method: 'POST', body: JSON.stringify({ jobs: small, delayMs }) });
  if (!r.ok) throw new Error(`queue said ${r.status}`);
}

function chunks<T>(a: T[], n: number): T[][] {
  const out: T[][] = [];
  for (let i = 0; i < a.length; i += n) out.push(a.slice(i, i + n));
  return out;
}

/** Does one job. Returns what is left to do again, if anything. */
export async function runJob(env: Env, j: Job): Promise<Job | null> {
  if (j.t === 'live') {
    await Promise.all(j.users.map((u) => push(env, u, j.event)));
    return null;
  }
  if (j.t === 'channel') {
    const f = await env.DB.prepare('SELECT user_id FROM channel_followers WHERE channel_id = ? AND user_id > ? ORDER BY user_id LIMIT 200').bind(j.channel, j.after).all<{ user_id: string }>();
    const users = f.results.map((x) => x.user_id);
    if (!users.length) return null;
    const more: Job[] = users.length === 200 ? [{ ...j, after: users[199] }] : [];
    await enqueue(env, [{ t: 'live', users: users.filter((u) => u !== j.skip), event: { type: 'channel', channel: j.channel } }, ...more]);
    return null;
  }
  const evs = j.sure ? [] : j.to.flatMap((x) => (x.ev ? [x.ev] : []));
  const waiting = evs.length
    ? new Set((await env.DB.prepare(`SELECT id FROM inbox WHERE id IN (${evs.map(() => '?').join(',')})`).bind(...evs).all<{ id: string }>()).results.map((x) => x.id))
    : new Set<string>();
  const again: typeof j.to = [];
  await Promise.all(
    j.to.map(async (x) => {
      if (x.ev && !j.sure && !waiting.has(x.ev)) return; // the phone has it
      try {
        const failed = await notify(env, x.user, x.title, x.body ?? j.body, { ...j.data, ...x.data }, x.tokens);
        if (failed.length) again.push({ ...x, tokens: failed });
      } catch (err) {
        log.warn('notification failed', { err });
        again.push(x);
      }
    }),
  );
  return again.length ? { ...j, sure: undefined, to: again } : null;
}

type Stored = { job: Job; at: number; tries: number };

/** The part that lives inside a queue Durable Object. */
export class JobQueue {
  constructor(private store: DurableObjectStorage, private env: Env) {}

  async add(jobs: Job[], delayMs: number) {
    const at = Date.now() + Math.max(0, Math.min(delayMs, 3600_000));
    const put: Record<string, Stored> = {};
    for (const job of jobs) put[this.key(at)] = { job, at, tries: 0 };
    const all = Object.entries(put);
    for (let i = 0; i < all.length; i += 100) await this.store.put(Object.fromEntries(all.slice(i, i + 100)));
    await this.arm(at);
  }

  /** Sorted by when they are due. */
  private key = (at: number) => `job:${String(at).padStart(14, '0')}:${randomId(8)}`;

  private async arm(at: number) {
    const cur = await this.store.getAlarm();
    if (!cur || cur > at || cur < Date.now()) await this.store.setAlarm(Math.max(at, Date.now() + 1));
  }

  async run() {
    const list = await this.store.list<Stored>({ prefix: 'job:', limit: 10 });
    const due = [...list].filter(([, v]) => v.at <= Date.now());
    await Promise.all(
      due.map(async ([key, v]) => {
        let left: Job | null = v.job;
        try {
          left = await runJob(this.env, v.job);
        } catch (err) {
          log.error('job failed', { job: v.job.t, tries: v.tries, err });
        }
        if (left) {
          const tries = v.tries + 1;
          if (tries >= MAX_TRIES) log.error('job given up', { job: v.job.t, tries });
          else {
            const at = Date.now() + 5000 * 4 ** v.tries; // 5 s, 20 s, 80 s, 5 min, 21 min
            await this.store.put(this.key(at), { job: left, at, tries });
          }
        }
        await this.store.delete(key);
      }),
    );
    const [next] = (await this.store.list<Stored>({ prefix: 'job:', limit: 1 })).values();
    if (next) await this.arm(next.at);
  }
}
