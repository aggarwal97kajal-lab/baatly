import { shownNames } from './privacy';
import { deliverMany, hubPush, push, tellHub } from './chat';
import { notify, pushConfigured } from './fcm';
import { enqueue } from './jobs';
import { addable } from './groups';
import { limit } from './safety';
import { Env, HttpError, json, now, readJson } from './util';

type Me = { id: string; name: string; username: string | null };
type Ctx = { req: Request; env: Env; url: URL; later?: (p: Promise<unknown>) => void };

/** Everyone sends to everyone, so keep it small enough for a phone. */
export const MAX_IN_CALL = 4;
/** Only sound: more fit. */
export const MAX_IN_VOICE = 8;

type Row = { id: string; group_id: string; creator: string; video: number; voice: number; created_at: number; ended_at: number | null };

async function groupMembers(env: Env, gid: string) {
  if (gid.startsWith('dm:')) return gid.slice(3).split('|');
  if (gid.startsWith('adhoc:')) {
    const a = await env.DB.prepare('SELECT user_id FROM adhoc_call_members WHERE call_id = ?').bind(gid.slice(6)).all<{ user_id: string }>();
    return a.results.map((x) => x.user_id);
  }
  const r = await env.DB.prepare('SELECT user_id FROM group_members WHERE group_id = ?').bind(gid).all<{ user_id: string }>();
  return r.results.map((x) => x.user_id);
}

/** A phone that crashed or lost its network never says it left: after this long without a word it has. */
const GONE_MS = 90_000;

async function inCall(env: Env, id: string) {
  const t = now();
  const r = await env.DB.prepare('SELECT user_id FROM group_call_members WHERE call_id = ? AND left_at IS NULL AND (seen_at > ? OR (seen_at IS NULL AND joined_at > ?))')
    .bind(id, t - GONE_MS, t - 2 * 3600_000)
    .all<{ user_id: string }>();
  return r.results.map((x) => x.user_id);
}

const DAY = 86_400_000;

/** Tells everyone who may join who is in it now: their chat list shows it. */
async function tellVoice(env: Env, call: Row, members: string[]) {
  const people = await inCall(env, call.id);
  const ev = (chat: string) => ({ type: 'voice', action: 'state', chat, callId: call.id, people });
  if (call.group_id.startsWith('dm:')) {
    await Promise.all(members.map((u) => push(env, u, ev(members.find((x) => x !== u) ?? u))));
  } else {
    await enqueue(env, [{ t: 'live', users: members, event: ev(call.group_id) }]);
  }
}

/** People whose phone went silent have left. The last one ends it. Returns who is left. */
async function sweepVoice(env: Env, call: Row, members: string[]) {
  const t = now();
  const gone = await env.DB.prepare('UPDATE group_call_members SET left_at = ? WHERE call_id = ? AND left_at IS NULL AND COALESCE(seen_at, joined_at) <= ? RETURNING user_id').bind(t, call.id, t - GONE_MS).all();
  const people = await inCall(env, call.id);
  // Just opened, its first person is still on the way in.
  if (!people.length && call.created_at < t - 60_000) await env.DB.prepare('UPDATE group_calls SET ended_at = ? WHERE id = ? AND ended_at IS NULL').bind(t, call.id).run();
  if (gone.results.length) await tellVoice(env, call, members);
  return people;
}

/** Voice chats: open one, or see which are open. */
async function voiceRoute(c: Ctx, me: Me, m: string): Promise<Response | null> {
  const env = c.env;
  const t = now();
  const bg = (x: Promise<unknown>) => (c.later ? c.later(x) : x.catch(() => {}));
  if (m === 'GET') {
    const r = await env.DB.prepare(
      `SELECT * FROM group_calls WHERE voice = 1 AND ended_at IS NULL AND created_at > ?2 AND (group_id IN (SELECT group_id FROM group_members WHERE user_id = ?1) OR id IN (SELECT call_id FROM adhoc_call_members WHERE user_id = ?1)) LIMIT 100`,
    )
      .bind(me.id, t - DAY)
      .all<Row>();
    const rooms = await Promise.all(
      r.results.map(async (x) => {
        const members = await groupMembers(env, x.group_id);
        const people = await sweepVoice(env, x, members);
        return { callId: x.id, chat: x.group_id.startsWith('dm:') ? (members.find((u) => u !== me.id) ?? '') : x.group_id, people };
      }),
    );
    return json({ rooms: rooms.filter((x) => x.people.length) });
  }
  if (m !== 'POST') return null;
  const b = await readJson<{ groupId?: string; to?: string; callId: string }>(c.req);
  const id = String(b.callId ?? '').slice(0, 64);
  if (!/^grp-[\w-]+$/.test(id)) throw new HttpError(400, 'BAD_CALL');
  let gid = String(b.groupId ?? '');
  const to = String(b.to ?? '');
  if (to) {
    // Same rule as calling them: not across a block, not before they accept my request.
    if (to === me.id || !(await addable(env, [to], me.id)).length) throw new HttpError(403, 'CANT_CALL', "Couldn't start a voice chat with this person.");
    gid = 'dm:' + [me.id, to].sort().join('|');
  } else if (/[:|]/.test(gid)) throw new HttpError(404, 'GROUP_NOT_FOUND');
  const members = await groupMembers(env, gid);
  if (!members.includes(me.id)) throw new HttpError(404, 'GROUP_NOT_FOUND');
  const running = await env.DB.prepare('SELECT * FROM group_calls WHERE group_id = ? AND voice = 1 AND ended_at IS NULL AND created_at > ? ORDER BY created_at DESC LIMIT 1').bind(gid, t - DAY).first<Row>();
  // Opened a moment ago counts too: two people who tap at once end up together.
  if (running && ((await sweepVoice(env, running, members)).length || running.created_at > t - 15_000)) return json({ callId: running.id, existing: true });
  await limit(env, 'voice', me.id, 20, 600);
  await env.DB.batch([
    env.DB.prepare('INSERT INTO group_calls (id, group_id, creator, video, voice, created_at) VALUES (?,?,?,0,1,?)').bind(id, gid, me.id, t),
    ...(to ? members.map((u) => env.DB.prepare('INSERT OR IGNORE INTO adhoc_call_members (call_id, user_id) VALUES (?,?)').bind(id, u)) : []),
  ]);
  bg(
    (async () => {
      const g = to ? null : await env.DB.prepare('SELECT name FROM groups WHERE id = ?').bind(gid).first<{ name: string }>();
      const names = await shownNames(env, me, to ? undefined : gid);
      // A line in the chat, also for who isn't there right now. No phone rings.
      const sent = await deliverMany(env, members.map((u) => ({ to: u, event: { type: 'voice', action: 'started', chat: to ? (u === me.id ? to : me.id) : gid, callId: id, from: me.id } })));
      if (!pushConfigured(env)) return;
      const data = { type: 'voice', chat: to ? me.id : gid, from: me.id, callId: id, ...(to ? {} : { group: gid }) };
      const others = sent.filter((x) => x.to !== me.id);
      const said = (u: string) => (to ? { title: names(u), body: 'Started a voice chat' } : { title: g?.name ?? 'Group', body: `${names(u)} started a voice chat` });
      if (others.length <= 60) {
        await Promise.all(others.map((x) => tellHub(env, x.to, { ev: { id: x.id, at: x.at }, live: x.live, note: { ...said(x.to), data } })));
      } else {
        await enqueue(env, [{ t: 'notify', body: 'Voice chat', data, to: others.map((x) => ({ user: x.to, ev: x.id, ...said(x.to) })) }], 2000);
      }
    })(),
  );
  return json({ callId: id, existing: false });
}

export async function groupCallRoute(c: Ctx, me: Me, m: string, p: string, web: string | null = null): Promise<Response | null> {
  const env = c.env;
  const t = now();
  // Which of my devices this is, as with calls between two.
  const dev = web ?? 'phone';
  const bg = (x: Promise<unknown>) => (c.later ? c.later(x) : x.catch(() => {}));

  // "Add person" on a 1:1 call: a small call between chosen people, no group needed.
  if (m === 'POST' && p === '/v1/gcalls/adhoc') {
    const b = await readJson<{ people: string[]; callId: string; video?: boolean; upgrade?: string; upgradePeer?: string }>(c.req);
    const id = String(b.callId ?? '').slice(0, 64);
    if (!id.startsWith('grp-')) throw new HttpError(400, 'BAD_CALL');
    const wanted = [...new Set((Array.isArray(b.people) ? b.people : []).map(String))].filter((u) => u !== me.id).slice(0, MAX_IN_CALL - 1);
    if (!wanted.length) throw new HttpError(400, 'BAD_CALL');
    await limit(env, 'gcall', me.id, 20, 600);
    // Same rule as calling them: not across a block, not before they accept my request.
    const ok = new Set(await addable(env, wanted, me.id));
    const people = wanted.filter((u) => ok.has(u));
    if (!people.some((u) => u !== b.upgradePeer)) throw new HttpError(403, 'CANT_CALL', "Couldn't add this person to the call.");
    const gid = `adhoc:${id}`;
    const stmts = [
      env.DB.prepare('INSERT INTO group_calls (id, group_id, creator, video, created_at) VALUES (?,?,?,?,?)').bind(id, gid, me.id, b.video ? 1 : 0, t),
      ...[me.id, ...people].map((u) => env.DB.prepare('INSERT OR IGNORE INTO adhoc_call_members (call_id, user_id) VALUES (?,?)').bind(id, u)),
    ];
    await env.DB.batch(stmts);
    const upgrade = String(b.upgrade ?? '');
    const names = await shownNames(env, me);
    bg(
      Promise.all(
        people.map(async (u) => {
          const name = names(u);
          const live = await push(env, u, { type: 'gcall', action: 'ring', callId: id, groupId: gid, from: me.id, video: !!b.video, upgrade: u === b.upgradePeer ? upgrade : '', name });
          if (pushConfigured(env) && !(upgrade && u === b.upgradePeer)) {
            try {
              await notify(env, u, name, b.video ? 'Group video call' : 'Group voice call', {
                type: 'call', callId: id, from: me.id, group: gid, video: b.video ? '1' : '0', live: String(live),
              });
            } catch {}
          }
        }),
      ),
    );
    return json({ callId: id, groupId: gid });
  }

  // Start a call in a group (or join the one already running there).
  if (p === '/v1/voice') return voiceRoute(c, me, m);

  if (m === 'POST' && p === '/v1/gcalls') {
    const b = await readJson<{ groupId: string; callId: string; video?: boolean; people?: string[] }>(c.req);
    const gid = String(b.groupId ?? '');
    const members = await groupMembers(env, gid);
    if (!members.includes(me.id)) throw new HttpError(404, 'GROUP_NOT_FOUND');
    const running = await env.DB.prepare('SELECT * FROM group_calls WHERE group_id = ? AND voice = 0 AND ended_at IS NULL AND created_at > ? ORDER BY created_at DESC LIMIT 1')
      .bind(gid, t - 6 * 3600_000)
      .first<Row>();
    if (running && (await inCall(env, running.id)).length > 0) return json({ callId: running.id, video: running.video === 1, existing: true });
    await limit(env, 'gcall', me.id, 20, 600);
    const id = String(b.callId ?? '').slice(0, 64);
    if (!id.startsWith('grp-')) throw new HttpError(400, 'BAD_CALL');
    await env.DB.prepare('INSERT INTO group_calls (id, group_id, creator, video, created_at) VALUES (?,?,?,?,?)').bind(id, gid, me.id, b.video ? 1 : 0, t).run();
    const g = await env.DB.prepare('SELECT name FROM groups WHERE id = ?').bind(gid).first<{ name: string }>();
    // Only the ones who were chosen ring; without a choice, everyone.
    const chosen = Array.isArray(b.people) && b.people.length ? new Set(b.people.map(String)) : null;
    const others = members.filter((u) => u !== me.id && (!chosen || chosen.has(u)));
    const names = await shownNames(env, me, gid);
    bg(
      Promise.all(
        others.map(async (u) => {
          const live = await push(env, u, { type: 'gcall', action: 'ring', callId: id, groupId: gid, from: me.id, video: !!b.video });
          if (pushConfigured(env)) {
            try {
              await notify(env, u, g?.name || 'Group call', `${names(u)} · ${b.video ? 'group video call' : 'group voice call'}`, {
                type: 'call',
                callId: id,
                from: me.id,
                group: gid,
                video: b.video ? '1' : '0',
                live: String(live),
              });
            } catch {}
          }
        }),
      ),
    );
    return json({ callId: id, video: !!b.video, existing: false });
  }

  const g = p.match(/^\/v1\/gcalls\/(grp-[\w-]+)(\/(join|leave|signal|alive|add|decline))?$/);
  if (!g) return null;
  const call = await env.DB.prepare('SELECT * FROM group_calls WHERE id = ?').bind(g[1]).first<Row>();
  if (!call) throw new HttpError(404, 'CALL_NOT_FOUND');
  const group = await groupMembers(env, call.group_id);
  // Someone from outside the group who was added to the call itself.
  const extra = /^(adhoc|dm):/.test(call.group_id) ? [] : (await env.DB.prepare('SELECT user_id FROM adhoc_call_members WHERE call_id = ?').bind(call.id).all<{ user_id: string }>()).results.map((x) => x.user_id);
  const members = [...new Set([...group, ...extra])];
  if (!members.includes(me.id)) throw new HttpError(404, 'CALL_NOT_FOUND');
  const action = g[3];
  /** Stops the ringing on my other devices, or takes the call away from them. */
  const taken = async (how: 'answer' | 'reject') => {
    await hubPush(env, me.id, { type: 'gcall', action: 'taken', callId: call.id, by: web ? 'web' : 'phone', how }, web ? undefined : 'web', web ? { but: web } : undefined);
    if (web && pushConfigured(env)) await notify(env, me.id, '', '', { type: 'call_taken', callId: call.id, how }).catch(() => []);
  };

  if (m === 'GET' && !action) {
    return json({ call: { id: call.id, groupId: call.group_id, video: call.video === 1, ended: call.ended_at != null, creator: call.creator, people: await inCall(env, call.id) } });
  }

  if (m === 'POST' && action === 'join') {
    if (call.ended_at) throw new HttpError(410, 'CALL_ENDED', 'This call has ended.');
    const beats = (await readJson<{ alive?: boolean }>(c.req).catch(() => ({}) as { alive?: boolean })).alive === true;
    const people = (await inCall(env, call.id)).filter((u) => u !== me.id);
    if (call.voice) {
      if (people.length >= MAX_IN_VOICE) throw new HttpError(409, 'CALL_FULL', `This voice chat is full. Up to ${MAX_IN_VOICE} people can be in it.`);
      if (call.group_id.startsWith('dm:') && !(await addable(env, members.filter((u) => u !== me.id), me.id)).length) throw new HttpError(403, 'CANT_CALL', "Couldn't join this voice chat.");
    } else if (people.length >= MAX_IN_CALL) throw new HttpError(409, 'CALL_FULL', `Group calls can have up to ${MAX_IN_CALL} people.`);
    await env.DB.prepare(
      'INSERT INTO group_call_members (call_id, user_id, joined_at, seen_at, dev) VALUES (?,?,?,?,?) ON CONFLICT(call_id, user_id) DO UPDATE SET joined_at = excluded.joined_at, seen_at = excluded.seen_at, dev = excluded.dev, left_at = NULL',
    )
      .bind(call.id, me.id, t, beats ? t : null, dev)
      .run();
    bg(Promise.all(people.map((u) => push(env, u, { type: 'gcall', action: 'joined', callId: call.id, from: me.id }))));
    if (call.voice) bg(tellVoice(env, call, members));
    else bg(taken('answer'));
    return json({ people, video: call.video === 1, groupId: call.group_id });
  }

  if (m === 'POST' && action === 'alive' && call.voice) {
    if (call.ended_at) return json({ ended: true, people: [] });
    // Its network was away for a while: it is still in.
    const back = await env.DB.prepare('UPDATE group_call_members SET seen_at = ?1, left_at = NULL WHERE call_id = ?2 AND user_id = ?3 RETURNING joined_at').bind(t, call.id, me.id).first();
    return json({ ended: !back, people: (await sweepVoice(env, call, members)).filter((u) => u !== me.id) });
  }

  if (m === 'POST' && action === 'alive') {
    const here = await env.DB.prepare('UPDATE group_call_members SET seen_at = ?1 WHERE call_id = ?2 AND user_id = ?3 AND left_at IS NULL AND COALESCE(dev, ?4) = ?4 RETURNING user_id').bind(t, call.id, me.id, dev).first();
    return json({ ended: call.ended_at != null || !here, people: (await inCall(env, call.id)).filter((u) => u !== me.id) });
  }

  // Someone in the call brings in others: they ring, everything else goes on.
  if (m === 'POST' && action === 'add') {
    const b = await readJson<{ people: string[] }>(c.req);
    const here = await inCall(env, call.id);
    if (call.ended_at || call.voice || !here.includes(me.id)) throw new HttpError(409, 'NOT_IN_CALL', "You're not in this call any more.");
    const wanted = [...new Set((Array.isArray(b.people) ? b.people : []).map(String))].filter((u) => !here.includes(u));
    if (!wanted.length) throw new HttpError(400, 'BAD_CALL');
    if (here.length + wanted.length > MAX_IN_CALL) throw new HttpError(409, 'CALL_FULL', `Group calls can have up to ${MAX_IN_CALL} people.`);
    await limit(env, 'gcall', me.id, 20, 600);
    const inside = new Set(group);
    const ok = new Set(await addable(env, wanted, me.id));
    const people = wanted.filter((u) => ok.has(u));
    if (!people.length) throw new HttpError(403, 'CANT_CALL', "Couldn't add this person to the call.");
    const out = people.filter((u) => !inside.has(u));
    if (out.length) await env.DB.batch(out.map((u) => env.DB.prepare('INSERT OR IGNORE INTO adhoc_call_members (call_id, user_id) VALUES (?,?)').bind(call.id, u)));
    const names = await shownNames(env, me);
    bg(
      Promise.all(
        people.map(async (u) => {
          const gid = inside.has(u) ? call.group_id : `adhoc:${call.id}`, name = names(u);
          const live = await push(env, u, { type: 'gcall', action: 'ring', callId: call.id, groupId: gid, from: me.id, video: call.video === 1, name });
          if (pushConfigured(env)) await notify(env, u, name, call.video ? 'Group video call' : 'Group voice call', { type: 'call', callId: call.id, from: me.id, group: gid, video: call.video ? '1' : '0', live: String(live) }).catch(() => []);
        }),
      ),
    );
    return json({ people });
  }

  if (m === 'POST' && action === 'decline') {
    const here = await inCall(env, call.id);
    if (here.includes(me.id)) return json({ ok: true, elsewhere: true });
    bg(Promise.all([taken('reject'), ...here.map((u) => push(env, u, { type: 'gcall', action: 'declined', callId: call.id, from: me.id }))]));
    return json({ ok: true });
  }

  if (m === 'POST' && action === 'leave') {
    // My other device has the call now: this one has nothing to end.
    const mine = await env.DB.prepare('SELECT dev FROM group_call_members WHERE call_id = ? AND user_id = ? AND left_at IS NULL').bind(call.id, me.id).first<{ dev: string | null }>();
    if (mine?.dev && mine.dev !== dev) return json({ ok: true, elsewhere: true });
    await env.DB.prepare('UPDATE group_call_members SET left_at = ? WHERE call_id = ? AND user_id = ?').bind(t, call.id, me.id).run();
    const people = await inCall(env, call.id);
    if (people.length === 0 && !call.ended_at) await env.DB.prepare('UPDATE group_calls SET ended_at = ? WHERE id = ?').bind(t, call.id).run();
    if (call.voice) {
      bg(Promise.all([tellVoice(env, call, members), ...people.map((u) => push(env, u, { type: 'gcall', action: 'left', callId: call.id, from: me.id }))]));
      return json({ ok: true });
    }
    // Nobody picked up and the caller hung up: stop everyone's ringing.
    const targets = people.length === 0 ? members.filter((u) => u !== me.id) : people;
    bg(Promise.all(targets.map((u) => push(env, u, { type: 'gcall', action: people.length === 0 ? 'ended' : 'left', callId: call.id, from: me.id }))));
    return json({ ok: true });
  }

  if (m === 'POST' && action === 'signal') {
    const b = await readJson<{ to: string; kind: string; data: string }>(c.req);
    const to = String(b.to ?? '');
    const kind = String(b.kind ?? '');
    const data = String(b.data ?? '');
    if (!['offer', 'answer', 'hold', 'state', 'react'].includes(kind) || (kind === 'react' && data.length > 16) || data.length > 60_000) throw new HttpError(400, 'BAD_SIGNAL');
    if (!members.includes(to)) throw new HttpError(404, 'USER_NOT_FOUND');
    await push(env, to, { type: 'gcall', action: kind, callId: call.id, from: me.id, data });
    return json({ ok: true });
  }
  return null;
}
