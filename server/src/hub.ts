import { applyDay } from './day';
import { DurableObject } from 'cloudflare:workers';
import { ACK_MS, chatRoute, userExists } from './chat';
import { freshToken, notify, pushConfigured } from './fcm';
import { groupRoute } from './groups';
import { enqueue, JobQueue, type Job } from './jobs';
import { log, logCtx } from './log';
import { record, routeOf } from './metrics';
import { presenceFor, shownName, waiting } from './privacy';
import { blocked } from './safety';
import { HttpError } from './util';
import type { Env } from './util';

const WATCH_MS = 150_000;
const GATE_MS = 10 * 60_000;

type Me = { id: string; phone: string; name: string; username: string | null; about: string };
type Gated = { at: number; exists: boolean; blocked: boolean; title: string; ask: boolean };
type Note = { title: string; body: string; data: Record<string, string> };

/**
 * One instance per user. Holds that user's live WebSocket(s), pushes events
 * to them, and tells people who have this user's chat open when they go
 * online/offline (instantly, respecting privacy). Uses hibernation.
 */
export class UserHub extends DurableObject<Env> {
  private jobs: JobQueue;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    this.jobs = new JobQueue(ctx.storage, env);
    this.ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair('ping', 'pong'));
  }

  /**
   * Sockets that are really alive. A phone that lost its network can leave a
   * socket that still looks open; the app pings every 15 s, so one that has
   * gone quiet for 45 s is dead: close it so messages go by push instead.
   */
  private openSockets(except?: WebSocket, only?: string | null) {
    const t = Date.now();
    return this.ctx.getWebSockets().filter((w) => {
      if (w === except || w.readyState !== WebSocket.OPEN) return false;
      const web = this.isWeb(w);
      if (only && (only === 'web') !== web) return false;
      let last = 0;
      try {
        last = (w.deserializeAttachment() as { at?: number } | null)?.at ?? 0;
      } catch {}
      try {
        const ping = this.ctx.getWebSocketAutoResponseTimestamp(w);
        if (ping) last = Math.max(last, ping.getTime());
      } catch {}
      // A tab in the background may only run something once a minute.
      if (last && t - last > (web ? 150_000 : 45_000)) {
        try {
          w.close(1001, 'stale');
        } catch {}
        return false;
      }
      return true;
    });
  }

  private isWeb = (w: WebSocket) => this.ctx.getTags(w).includes('web');

  /** Is this person looking at BAATLY? A browser counts while its page is in front. */
  private here(except?: WebSocket) {
    return this.openSockets(except).some((w) => !this.isWeb(w) || (w.deserializeAttachment() as { seen?: boolean } | null)?.seen === true);
  }

  async fetch(req: Request): Promise<Response> {
    const url = new URL(req.url);
    const uid = req.headers.get('x-user');
    if (uid) await this.ctx.storage.put('uid', uid);
    const meHdr = req.headers.get('x-me');
    if (meHdr) {
      try {
        await this.ctx.storage.put('me', JSON.parse(decodeURIComponent(meHdr)));
      } catch {}
    }

    if (req.headers.get('upgrade')?.toLowerCase() === 'websocket') {
      const wasOnline = this.here();
      const pair = new WebSocketPair();
      const session = req.headers.get('x-session');
      const web = req.headers.get('x-web') === '1';
      this.ctx.acceptWebSocket(pair[1], [...(session ? [session] : []), ...(web ? ['web'] : [])]);
      pair[1].serializeAttachment({ at: Date.now() });
      if (!wasOnline && !web) this.ctx.waitUntil(Promise.all([this.tellWatchers(true), this.tellAwaited()]));
      return new Response(null, { status: 101, webSocket: pair[0] });
    }
    if (url.pathname === '/push') {
      const body = await req.text();
      let n = 0;
      const to = url.searchParams.get('to'), but = url.searchParams.get('but');
      for (const ws of this.openSockets(undefined, url.searchParams.get('only'))) {
        const tags = to || but ? this.ctx.getTags(ws) : [];
        if ((to && !tags.includes(to)) || (but && tags.includes(but))) continue;
        try {
          ws.send(body);
          if (!this.isWeb(ws)) n++;
        } catch {}
      }
      return Response.json({ live: n });
    }
    if (url.pathname === '/signout') {
      const { keep, only } = (await req.json()) as { keep?: string; only?: string };
      await this.ctx.storage.delete('phones'); // that login's phone gets nothing any more
      for (const ws of this.ctx.getWebSockets(only)) {
        if (keep && this.ctx.getTags(ws).includes(keep)) continue;
        try {
          ws.send(JSON.stringify({ type: 'signed_out' }));
          ws.close(4001, 'signed out');
        } catch {}
      }
      return Response.json({ ok: true });
    }
    if (url.pathname === '/queue') {
      const b = (await req.json()) as { path: string; body: unknown };
      const key = `q:${Date.now()}:${crypto.randomUUID()}`;
      await this.ctx.storage.put(key, { rid: key, path: b.path, body: b.body, tries: 0 });
      this.ctx.waitUntil(this.run(key));
      return Response.json({ ok: true });
    }
    if (url.pathname === '/shelf') return Response.json(await this.shelf());
    if (url.pathname === '/phones-changed') {
      await this.ctx.storage.delete('phones');
      return Response.json({ ok: true });
    }
    if (url.pathname === '/msg') {
      // A message for me, and what to say about it if BAATLY isn't open: all from here, so nobody waits.
      const { to, ev, note, live } = (await req.json()) as { to: string; ev: { id: string; at: number }; note?: Note; live?: number };
      let n = live ?? 0;
      if (live === undefined) {
        const out = JSON.stringify(ev);
        for (const ws of this.openSockets()) {
          try {
            ws.send(out);
            if (!this.isWeb(ws)) n++;
          } catch {}
        }
      }
      if (note) this.ctx.waitUntil(this.wake(to, ev, note, n > 0));
      return Response.json({ live: n });
    }
    if (url.pathname === '/jobs') {
      const b = (await req.json()) as { jobs: Job[]; delayMs: number };
      await this.jobs.add(b.jobs, b.delayMs);
      return Response.json({ ok: true });
    }
    if (url.pathname === '/day') {
      // Dynamic profile changed: show what fits now, and know when to look again.
      const { uid } = (await req.json()) as { uid: string };
      await this.day(uid);
      await this.armTimers();
      return Response.json({ ok: true });
    }
    if (url.pathname === '/awaited') {
      // Someone keeps a message for when this person is online.
      const { who } = (await req.json()) as { who: string };
      const online = this.here();
      if (!online) await this.ctx.storage.put('wait:' + who, 1);
      return Response.json({ online });
    }
    if (url.pathname === '/came-online') {
      const { user } = (await req.json()) as { user: string };
      await this.release(user);
      return Response.json({ ok: true });
    }
    if (url.pathname === '/forget') {
      // The account is deleted: nothing it had planned may still go out.
      await this.ctx.storage.deleteAlarm();
      await this.ctx.storage.deleteAll();
      return Response.json({ ok: true });
    }
    if (url.pathname === '/gate-reset') {
      const { other } = (await req.json()) as { other: string };
      // '*': how I appear to people has changed.
      if (other === '*') await this.ctx.storage.delete([...(await this.ctx.storage.list({ prefix: 'g:', limit: 128 })).keys()]);
      else await this.ctx.storage.delete('g:' + other);
      return Response.json({ ok: true });
    }
    if (url.pathname === '/presence') {
      const online = this.here();
      const lastSeen = (await this.ctx.storage.get<number>('lastSeen')) ?? null;
      return Response.json({ online, lastSeen });
    }
    if (url.pathname === '/watch') {
      const { watcher } = (await req.json()) as { watcher: string };
      const w = (await this.ctx.storage.get<Record<string, number>>('watchers')) ?? {};
      const t = Date.now();
      for (const k of Object.keys(w)) if (w[k] < t) delete w[k];
      w[watcher] = t + WATCH_MS;
      await this.ctx.storage.put('watchers', w);
      return Response.json({ ok: true });
    }
    const sr = url.pathname.match(/^\/(scheduled|reminders)(?:\/([\w-]+))?$/);
    if (sr) return this.timed(req, sr[1] === 'scheduled' ? 's:' : 'r:', sr[2]);
    return new Response('not found', { status: 404 });
  }

  /** The key to Google's push service, asked for before the old one ends. Only the instance named 'fcm' does this. */
  private async shelf() {
    const kept = await this.ctx.storage.get<{ token: string; exp: number }>('shelf');
    if (kept && kept.exp * 1000 - 660_000 > Date.now()) return kept;
    const v = await freshToken(this.env);
    if (!v) return null;
    await this.ctx.storage.put('shelf', v);
    await this.ctx.storage.setAlarm(v.exp * 1000 - 600_000);
    return v;
  }

  /** Wakes my phone. `live`: something was connected, which may be a phone that has just gone: a moment to answer first. */
  private async wake(uid: string, ev: { id: string; at: number }, note: Note, live: boolean) {
    if (live) {
      await new Promise((r) => setTimeout(r, ACK_MS));
      if (!(await this.env.DB.prepare('SELECT 1 FROM inbox WHERE id = ?').bind(ev.id).first())) return; // it has it
    }
    let left: string[] | undefined;
    try {
      left = await notify(this.env, uid, note.title, note.body, note.data, undefined, this.ctx.storage);
      if (ev.id) record(this.env, (p) => this.ctx.waitUntil(p), 'TICK handed-to-google', Date.now() - ev.at, 200);
    } catch (err) {
      log.warn('notification failed', { err });
    }
    if (left && !left.length) return;
    // Google was busy: the queue tries again later, if it is still needed.
    await enqueue(this.env, [{ t: 'notify', body: note.body, data: note.data, to: [{ user: uid, title: note.title, ev: ev.id, ...(left ? { tokens: left } : {}) }] }], 5000).catch((err) => log.error('notify failed', { err }));
  }

  // ------------------------------------------------------------ scheduled messages / reminders
  private async timed(req: Request, prefix: 's:' | 'r:', id?: string): Promise<Response> {
    if (req.method === 'GET') {
      const all = await this.ctx.storage.list<{ id: string; at: number }>({ prefix });
      if (prefix === 's:') for (const [k, v] of await this.ctx.storage.list<{ id: string; at: number }>({ prefix: 'o:' })) all.set(k, v);
      return Response.json({ items: [...all.values()].map((v) => ({ id: v.id, at: v.at, chat: (v as { chat?: string }).chat ?? null })) });
    }
    if (req.method === 'DELETE' && id) {
      const existed = (await this.ctx.storage.delete(prefix + id)) || (prefix === 's:' && (await this.ctx.storage.delete('o:' + id)));
      await this.armTimers();
      return Response.json({ ok: true, existed });
    }
    if (req.method === 'POST') {
      const b = (await req.json()) as { id?: string; at?: number; path?: string; body?: unknown; chat?: string; msgId?: string; when?: string; to?: string; after?: number };
      const tid = String(b.id ?? '').slice(0, 80);
      const t = Date.now();
      // `after`: so many ms from now, whatever the phone's clock says (undo time).
      const at = b.after === undefined ? Number(b.at ?? 0) : t + Math.min(60_000, Math.max(0, Number(b.after) || 0));
      if (prefix === 's:' && b.when === 'online') {
        if (!/^[\w-]{4,80}$/.test(tid) || b.path !== '/v1/messages') return Response.json({ error: 'BAD_PATH' }, { status: 400 });
        if ((await this.ctx.storage.list({ prefix: 'o:' })).size >= 100) return Response.json({ error: 'TOO_MANY' }, { status: 429 });
        await this.ctx.storage.put('o:' + tid, { id: tid, at: 0, to: String(b.to), path: b.path, body: b.body, chat: String(b.chat ?? '') });
        return Response.json({ ok: true });
      }
      if (!/^[\w-]{4,80}$/.test(tid) || !(at > t - 60_000) || at > t + 366 * 86400_000) return Response.json({ error: 'BAD_TIME' }, { status: 400 });
      const count = (await this.ctx.storage.list({ prefix })).size;
      if (count >= 200) return Response.json({ error: 'TOO_MANY' }, { status: 429 });
      if (prefix === 's:') {
        const path = String(b.path ?? '');
        if (path !== '/v1/messages' && !/^\/v1\/groups\/[\w-]+\/messages$/.test(path)) return Response.json({ error: 'BAD_PATH' }, { status: 400 });
        await this.ctx.storage.put(prefix + tid, { id: tid, at, path, body: b.body, chat: String(b.chat ?? '') });
      } else {
        await this.ctx.storage.put(prefix + tid, { id: tid, at, chat: String(b.chat ?? ''), msgId: String(b.msgId ?? '') });
      }
      await this.armTimers();
      return Response.json({ ok: true });
    }
    return new Response('not found', { status: 404 });
  }

  /** Alarm at the earliest of: pending retries, scheduled messages, reminders. */
  private async armTimers() {
    let next = Infinity;
    for (const prefix of ['s:', 'r:']) {
      const all = await this.ctx.storage.list<{ at: number }>({ prefix });
      for (const v of all.values()) next = Math.min(next, v.at);
    }
    const day = await this.ctx.storage.get<{ at: number }>('day');
    if (day) next = Math.min(next, day.at);
    if ((await this.ctx.storage.list({ prefix: 'q:', limit: 1 })).size > 0) next = Math.min(next, Date.now() + 5_000);
    if (next === Infinity) return;
    const cur = await this.ctx.storage.getAlarm();
    if (!cur || cur > next || cur < Date.now()) await this.ctx.storage.setAlarm(Math.max(next, Date.now() + 500));
  }

  private toSockets(obj: unknown) {
    const out = JSON.stringify(obj);
    for (const w of this.openSockets()) {
      try {
        w.send(out);
      } catch {}
    }
  }

  /** They opened BAATLY: tell everyone who keeps a message for that moment. */
  private async tellAwaited() {
    const uid = await this.ctx.storage.get<string>('uid');
    if (!uid) return;
    const who = await this.ctx.storage.list({ prefix: 'wait:', limit: 200 });
    await Promise.all(
      [...who.keys()].map(async (k) => {
        try {
          await this.env.HUB.get(this.env.HUB.idFromName(k.slice(5))).fetch('https://hub/came-online', { method: 'POST', body: JSON.stringify({ user: uid }) });
          await this.ctx.storage.delete(k);
        } catch {} // the next time they open it
      }),
    );
  }

  /** `user` is online: what waited for that goes out now, in the order it was written. */
  private async release(user: string) {
    const all = await this.ctx.storage.list<{ id: string; to: string; path: string; body: unknown; chat: string }>({ prefix: 'o:' });
    for (const [key, v] of all) {
      if (v.to !== user) continue;
      const qk = `q:${Date.now()}:onl-${v.id}`;
      await this.ctx.storage.put(qk, { rid: `onl-${v.id}`, path: v.path, body: v.body, tries: 0 });
      await this.ctx.storage.delete(key);
      await this.run(qk);
      this.toSockets({ type: 'sched_sent', msgId: v.id, chat: v.chat });
    }
  }

  private async day(uid: string) {
    const at = await applyDay(this.env, uid);
    if (at) await this.ctx.storage.put('day', { at, uid });
    else await this.ctx.storage.delete('day');
  }

  private async fireDue() {
    const t = Date.now();
    const day = await this.ctx.storage.get<{ at: number; uid: string }>('day');
    if (day && day.at <= t) {
      try {
        await this.day(day.uid);
      } catch {
        await this.ctx.storage.put('day', { ...day, at: t + 60_000 }); // in a minute again
      }
    }
    const sched = await this.ctx.storage.list<{ id: string; at: number; path: string; body: unknown; chat: string }>({ prefix: 's:' });
    for (const [key, v] of sched) {
      if (v.at > t) continue;
      const qk = `q:${t}:sch-${v.id}`;
      await this.ctx.storage.put(qk, { rid: `sch-${v.id}`, path: v.path, body: v.body, tries: 0 });
      await this.ctx.storage.delete(key);
      await this.run(qk);
      this.toSockets({ type: 'sched_sent', msgId: v.id, chat: v.chat });
    }
    const rem = await this.ctx.storage.list<{ id: string; at: number; chat: string; msgId: string }>({ prefix: 'r:' });
    const uid = await this.ctx.storage.get<string>('uid');
    for (const [key, v] of rem) {
      if (v.at > t) continue;
      await this.ctx.storage.delete(key);
      this.toSockets({ type: 'reminder', id: v.id, chat: v.chat, msgId: v.msgId });
      if (uid && pushConfigured(this.env)) {
        try {
          await notify(this.env, uid, 'Reminder', 'Reminder', { type: 'reminder', id: v.id, rchat: v.chat, msgId: v.msgId });
        } catch {}
      }
    }
  }

  private async tellWatchers(online: boolean) {
    const uid = await this.ctx.storage.get<string>('uid');
    const w = (await this.ctx.storage.get<Record<string, number>>('watchers')) ?? {};
    if (!uid) return;
    const t = Date.now();
    const lastSeen = online ? null : ((await this.ctx.storage.get<number>('lastSeen')) ?? t);
    await Promise.all(
      Object.entries(w)
        .filter(([, exp]) => exp > t)
        .map(async ([watcher]) => {
          try {
            const p = await presenceFor(this.env, uid, watcher, online, lastSeen);
            await this.env.HUB.get(this.env.HUB.idFromName(watcher)).fetch('https://hub/push', {
              method: 'POST',
              body: JSON.stringify({ type: 'presence', user: uid, ...p }),
            });
          } catch {}
        }),
    );
  }

  private async closed(ws: WebSocket) {
    // A hidden browser wasn't here, so nothing changes when it goes.
    if (this.isWeb(ws) && (ws.deserializeAttachment() as { seen?: boolean } | null)?.seen !== true) return;
    await this.ctx.storage.put('lastSeen', Date.now());
    if (!this.here(ws)) await this.tellWatchers(false);
  }

  // ------------------------------------------------------------ fast send
  // The phone sends messages over its open socket. We store the message here
  // (on-disk, instant), answer "accepted" right away (= ✓), then deliver it.
  // If delivery can't finish now, an alarm retries it.
  async webSocketMessage(ws: WebSocket, data: string | ArrayBuffer) {
    const web = this.isWeb(ws);
    const seen = web && (ws.deserializeAttachment() as { seen?: boolean } | null)?.seen === true;
    try {
      ws.serializeAttachment({ at: Date.now(), ...(seen ? { seen } : {}) });
    } catch {}
    if (ws.readyState !== WebSocket.OPEN) return; // signed out a moment ago
    if (typeof data !== 'string' || data === 'ping') return;
    let m: { type?: string; rid?: string; path?: string; body?: unknown };
    try {
      m = JSON.parse(data);
    } catch {
      return;
    }
    if (web && m.type !== 'send') {
      // Its page came to the front, or went away.
      const now = (m as { on?: boolean }).on === true;
      if (m.type !== 'seen' || now === seen) return;
      const was = this.here();
      ws.serializeAttachment({ at: Date.now(), seen: now });
      if (this.here() === was) return;
      if (!now) await this.ctx.storage.put('lastSeen', Date.now());
      await Promise.all([this.tellWatchers(now), now ? this.tellAwaited() : null]);
      return;
    }
    if (m.type !== 'send' || !m.rid || !m.path) return;
    const path = String(m.path);
    if (path !== '/v1/messages' && path !== '/v1/receipts' && !/^\/v1\/groups\/[\w-]+\/messages$/.test(path)) {
      ws.send(JSON.stringify({ type: 'ack', rid: m.rid, ok: false }));
      return;
    }
    const key = `q:${Date.now()}:${m.rid}`;
    await this.ctx.storage.put(key, { rid: m.rid, path, body: m.body, tries: 0 });
    ws.send(JSON.stringify({ type: 'ack', rid: m.rid, ok: true }));
    this.ctx.waitUntil(this.run(key));
  }

  private sent: number[] = [];

  /**
   * Is `to` a real user who hasn't blocked me (or I them), and how do I appear there? Kept here: blocking and
   * accepting clear it at once, and anything else is looked up again behind a message that uses it.
   */
  private async gate(me: Me, to: string, free = false) {
    // Same limit as before (120 a minute), counted in memory.
    const t = Date.now();
    this.sent = this.sent.filter((x) => t - x < 60_000);
    if (!free && this.sent.length >= 120) throw new HttpError(429, 'SLOW_DOWN', "You're sending too fast. Please wait a moment.");
    if (!free) this.sent.push(t);
    const k = 'g:' + to;
    const saved = await this.ctx.storage.get<Gated>(k);
    const look = async () => {
      const [exists, isBlocked, title, ask] = await Promise.all([userExists(this.env, to), blocked(this.env, me.id, to), shownName(this.env, me, to), waiting(this.env, to, me.id)]);
      const v: Gated = { at: t, exists, blocked: isBlocked, title, ask };
      if (exists) await this.ctx.storage.put(k, v);
      else await this.ctx.storage.delete(k);
      return v;
    };
    if (!saved || saved.title === undefined || t - saved.at > 12 * 3600_000) return look();
    if (t - saved.at > GATE_MS) this.ctx.waitUntil(look().then(() => {}, () => {}));
    return saved;
  }

  private async run(key: string) {
    // Kept, and sent when the database is back.
    if (this.env.MAINTENANCE) return void (await this.ctx.storage.setAlarm(Date.now() + 60_000));
    const item = await this.ctx.storage.get<{ rid: string; path: string; body: unknown; tries: number }>(key);
    const me = await this.ctx.storage.get<{ id: string; phone: string; name: string; username: string | null; about: string }>('me');
    if (!item || !me) return;
    const url = new URL(`https://hub${item.path}`);
    const c = {
      req: new Request(url, { method: 'POST', body: JSON.stringify(item.body ?? {}), headers: { 'content-type': 'application/json' } }),
      env: this.env,
      url,
      later: (p: Promise<unknown>) => this.ctx.waitUntil(p.catch(() => {})),
      gate: (to: string, free?: boolean) => this.gate(me, to, free),
    };
    // Messages come in over the open connection, not as requests: time them here.
    const route = routeOf('LIVE', item.path);
    const start = Date.now();
    const done = (status: number) => record(this.env, (p) => this.ctx.waitUntil(p), route, Date.now() - start, status);
    try {
      await logCtx.run({ rid: item.rid, route, user: me.id }, async () => {
        if (item.path === '/v1/messages' || item.path === '/v1/receipts') await chatRoute(c, me, 'POST', item.path, '');
        else await groupRoute(c, me, 'POST', item.path);
      });
      done(200);
      await this.ctx.storage.delete(key);
    } catch (e) {
      const status = e instanceof HttpError ? e.status : 0;
      done(status || 500);
      if (!status) log.error('live message failed', { rid: item.rid, route, user: me.id, err: e, tries: item.tries });
      // Bad request / not allowed: give up and tell the phone.
      if ((status >= 400 && status < 500 && status !== 429) || item.tries >= 8) {
        await this.ctx.storage.delete(key);
        const msgId = (item.body as { msgId?: string })?.msgId;
        const out = JSON.stringify({ type: 'send_failed', rid: item.rid, msgId, error: e instanceof HttpError ? e.code : 'ERROR' });
        for (const w of this.openSockets()) {
          try {
            w.send(out);
          } catch {}
        }
        return;
      }
      item.tries++;
      await this.ctx.storage.put(key, item);
      const at = Date.now() + Math.min(60_000, 2_000 * 2 ** item.tries);
      const cur = await this.ctx.storage.getAlarm();
      if (!cur || cur > at) await this.ctx.storage.setAlarm(at);
    }
  }

  async alarm() {
    if (this.env.MAINTENANCE) return void (await this.ctx.storage.setAlarm(Date.now() + 60_000));
    // The instances named jobs:N are queues; the others belong to a person.
    if ((await this.ctx.storage.list({ prefix: 'job:', limit: 1 })).size) return logCtx.run({ rid: `job-${Date.now()}` }, () => this.jobs.run());
    if (await this.ctx.storage.get('shelf')) return void (await this.shelf());
    await this.fireDue();
    const pending = await this.ctx.storage.list({ prefix: 'q:' });
    for (const key of pending.keys()) await this.run(key);
    await this.armTimers();
  }

  async webSocketClose(ws: WebSocket, code: number) {
    try {
      ws.close(code === 1005 || code === 1006 ? 1000 : code);
    } catch {}
    await this.closed(ws);
  }

  async webSocketError(ws: WebSocket) {
    await this.closed(ws);
  }
}
