import { log } from './log';
import { shownName, waiting } from './privacy';
import { hubPush, push } from './chat';
import { notify, pushConfigured } from './fcm';
import { blocked, limit } from './safety';
import { Env, HttpError, json, now, readJson, fetchT } from './util';

type Me = { id: string; name: string; username: string | null };
type Ctx = { req: Request; env: Env; url: URL };

const RING_MS = 50_000;

/** STUN always; Cloudflare TURN relay too when TURN_KEY_ID / TURN_KEY_TOKEN are set. */
async function iceServers(env: Env) {
  const servers: unknown[] = [{ urls: ['stun:stun.cloudflare.com:3478', 'stun:stun.l.google.com:19302'] }];
  if (env.TURN_KEY_ID && env.TURN_KEY_TOKEN) {
    try {
      const r = await fetchT(`https://rtc.live.cloudflare.com/v1/turn/keys/${env.TURN_KEY_ID}/credentials/generate-ice-servers`, {
        method: 'POST',
        headers: { authorization: `Bearer ${env.TURN_KEY_TOKEN}`, 'content-type': 'application/json' },
        body: JSON.stringify({ ttl: 86400 }),
      }, 5000);
      if (r.ok) {
        const j = (await r.json()) as { iceServers?: unknown };
        if (Array.isArray(j.iceServers)) servers.push(...j.iceServers);
        else if (j.iceServers) servers.push(j.iceServers);
      }
    } catch (e) {
      log.error('TURN credentials failed', { err: e });
    }
  }
  return servers;
}

export async function callRoute(c: Ctx, me: Me, m: string, p: string, web: string | null = null): Promise<Response | null> {
  const env = c.env;
  const t = now();
  // Which of my devices this is: the phone, or the login of a computer.
  const dev = web ?? 'phone', others = web ? { but: web } : undefined;

  if (m === 'GET' && p === '/v1/calls/ice') return json({ iceServers: await iceServers(env), turn: !!(env.TURN_KEY_ID && env.TURN_KEY_TOKEN) });

  if (m === 'POST' && p === '/v1/calls') {
    const b = await readJson<{ to: string; callId: string; video?: boolean; share?: boolean; offer: string; note?: string }>(c.req);
    const to = String(b.to ?? '');
    const id = String(b.callId ?? '').slice(0, 64);
    const offer = String(b.offer ?? '');
    // Why they call, sealed for the other phone. Too long: the call matters more.
    const note = b.note && String(b.note).length <= 2000 ? String(b.note) : null;
    if (!id || !offer || offer.length > 60_000) throw new HttpError(400, 'BAD_CALL');
    if (to === me.id || !(await env.DB.prepare('SELECT 1 FROM users WHERE id = ?').bind(to).first())) throw new HttpError(404, 'USER_NOT_FOUND');
    await limit(env, 'call', me.id, 20, 600);
    if (await blocked(env, me.id, to)) throw new HttpError(403, 'CANT_CALL', "Couldn't place this call.");
    if (await waiting(env, to, me.id)) throw new HttpError(403, 'NOT_ACCEPTED', "You can call once they accept your message request.");
    await env.DB.prepare('INSERT INTO calls (id, caller, callee, video, offer, created_at, note, caller_dev) VALUES (?,?,?,?,?,?,?,?)').bind(id, me.id, to, b.video ? 1 : 0, offer, t, note, dev).run();
    const live = await push(env, to, { type: 'call', action: 'offer', callId: id, from: me.id, video: !!b.video, offer, ...(note ? { note } : {}) });
    if (pushConfigured(env)) {
      try {
        await notify(env, to, await shownName(env, me, to), b.share ? 'Wants to show you their screen' : b.video ? 'Incoming video call' : 'Incoming voice call', {
          type: 'call',
          callId: id,
          from: me.id,
          video: b.video ? '1' : '0',
          live: String(live),
          ...(b.share ? { share: '1' } : {}),
          ...(note ? { note } : {}),
        });
      } catch {}
    }
    return json({ ok: true });
  }

  // What is ringing for me now: for a browser that has just come back.
  if (m === 'GET' && p === '/v1/calls/ringing') {
    const r = await env.DB.prepare("SELECT id, caller, video, offer, note FROM calls WHERE callee = ? AND status = 'ringing' AND created_at > ? ORDER BY created_at DESC LIMIT 1")
      .bind(me.id, t - RING_MS + 5000).first<{ id: string; caller: string; video: number; offer: string; note: string | null }>();
    return json({ call: r ? { ...r, video: r.video === 1 } : null });
  }

  // Recent calls (both directions), so a phone that was off can fill its call log and chat history.
  if (m === 'GET' && p === '/v1/calls/recent') {
    const since = Number(c.url.searchParams.get('since') ?? 0) || 0;
    const rows = await env.DB.prepare(
      'SELECT id, caller, callee, video, status, created_at, answered_at, ended_at, note FROM calls WHERE (caller = ? OR callee = ?) AND created_at > ? ORDER BY created_at DESC LIMIT 100',
    ).bind(me.id, me.id, since).all<{ id: string; caller: string; callee: string; video: number; status: string; created_at: number; answered_at: number | null; ended_at: number | null; note: string | null }>();
    const calls = rows.results
      .map((r) => ({
        ...r,
        video: r.video === 1,
        status: r.status === 'ringing' && t - r.created_at >= RING_MS ? 'missed' : r.status,
      }))
      .filter((r) => r.status !== 'ringing' && r.status !== 'answered');
    return json({ calls });
  }

  const g = p.match(/^\/v1\/calls\/([\w-]+)(\/signal)?$/);
  if (!g) return null;
  const call = await env.DB.prepare('SELECT * FROM calls WHERE id = ?').bind(g[1]).first<{
    id: string; caller: string; callee: string; video: number; offer: string; status: string; created_at: number; note: string | null; caller_dev: string | null; callee_dev: string | null;
  }>();
  if (!call || (call.caller !== me.id && call.callee !== me.id)) throw new HttpError(404, 'CALL_NOT_FOUND');
  const other = call.caller === me.id ? call.callee : call.caller;

  if (m === 'GET' && !g[2]) {
    const ringing = call.status === 'ringing' && t - call.created_at < RING_MS;
    return json({ call: { id: call.id, caller: call.caller, video: call.video === 1, status: ringing ? 'ringing' : call.status, offer: ringing ? call.offer : null, note: ringing ? call.note : null } });
  }

  if (m === 'POST' && g[2]) {
    const b = await readJson<{ action: string; data?: string }>(c.req);
    const action = String(b.action ?? '');
    if (!['answer', 'ice', 'end', 'reject', 'ringing', 'busy', 'reoffer', 'reanswer', 'cam', 'hold', 'react'].includes(action) || (action === 'react' && String(b.data ?? '').length > 16)) throw new HttpError(400, 'BAD_ACTION');
    const caller = call.caller === me.id;
    // My other device is in this call: this one has no say in it any more (its ringing running out, say).
    const has = caller ? call.caller_dev : call.callee_dev;
    if (has && has !== dev && action !== 'answer') return json({ ok: true, elsewhere: true });
    if (action === 'answer') {
      // Both of my devices can say yes in the same moment. The first one gets it.
      const won = await env.DB.prepare("UPDATE calls SET status = 'answered', answered_at = ?1, callee_dev = ?2 WHERE id = ?3 AND callee = ?4 AND (status = 'ringing' OR (status = 'answered' AND callee_dev = ?2))").bind(t, dev, call.id, me.id).run();
      if (!won.meta.changes) throw new HttpError(409, call.status === 'ringing' || call.status === 'answered' ? 'TAKEN' : 'CALL_OVER', 'This call was answered on your other device.');
    }
    if (action === 'reject' || action === 'busy') {
      const no = await env.DB.prepare("UPDATE calls SET status = 'rejected', ended_at = ?1, callee_dev = ?2 WHERE id = ?3 AND status = 'ringing'").bind(t, dev, call.id).run();
      if (!no.meta.changes) return json({ ok: true, elsewhere: true });
    }
    if (!caller && ['answer', 'reject', 'busy'].includes(action)) {
      await hubPush(env, me.id, { type: 'call', action: 'taken', callId: call.id, by: web ? 'web' : 'phone', how: action === 'answer' ? 'answer' : 'reject' }, web ? undefined : 'web', others);
      // A phone that only shows the notification hears it this way.
      if (web && pushConfigured(env)) await notify(env, me.id, '', '', { type: 'call_taken', callId: call.id, how: action === 'answer' ? 'answer' : 'reject' }).catch(() => []);
    }
    if (action === 'end') {
      const status = call.status === 'answered' ? 'ended' : call.status === 'rejected' ? 'rejected' : 'missed';
      await env.DB.prepare('UPDATE calls SET status = ?, ended_at = ? WHERE id = ?').bind(status, t, call.id).run();
      // Caller gave up before it was picked up: tell the callee's phone (delivered whenever it's online).
      if (status === 'missed' && call.status === 'ringing' && me.id === call.caller && pushConfigured(env)) {
        try {
          await notify(env, call.callee, await shownName(env, me, call.callee), call.video === 1 ? 'Missed video call' : 'Missed voice call', {
            type: 'missed_call',
            callId: call.id,
            from: me.id,
            video: call.video === 1 ? '1' : '0',
            at: String(call.created_at),
            ...(call.note ? { note: call.note } : {}),
          });
        } catch {}
      }
    }
    await push(env, other, { type: 'call', action, callId: call.id, from: me.id, data: b.data ?? null });
    // My other device puts it in its list too.
    if (['end', 'reject', 'busy'].includes(action)) await hubPush(env, me.id, { type: 'call', action: 'over', callId: call.id }, web ? undefined : 'web', others);
    return json({ ok: true });
  }
  return null;
}
