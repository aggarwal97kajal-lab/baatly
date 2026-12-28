import { ACK_MS, deliverMany, messageId, push, tellHub } from './chat';
import { enqueue } from './jobs';
import { pushConfigured } from './fcm';
import { allowed, facesFor, photoAllowed, privacyOf, shownNames, numbersFor } from './privacy';
import { blocked, limit } from './safety';
import { Env, HttpError, json, now, randomId, readJson } from './util';

type Me = { id: string; name: string; username: string | null };
type Ctx = { req: Request; env: Env; url: URL; later?: (p: Promise<unknown>) => void };

const MAX_MEMBERS = 256;

async function membership(env: Env, gid: string, uid: string) {
  return env.DB.prepare('SELECT role FROM group_members WHERE group_id = ? AND user_id = ?').bind(gid, uid).first<{ role: string }>();
}

async function memberIds(env: Env, gid: string) {
  const r = await env.DB.prepare('SELECT user_id FROM group_members WHERE group_id = ?').bind(gid).all<{ user_id: string }>();
  return r.results.map((x) => x.user_id);
}

type Member = { group_id: string; id: string; role: string; tag: string | null; tag_color: number; name: string; phone: string; username: string | null; photo_ver: number; x25519: string | null; identity: string | null; as_name: string | null; as_ver: number | null };

/** Several groups with their members, in a few queries however many groups there are. */
async function infos(env: Env, gids: string[], viewer: string) {
  const groups: Record<string, unknown>[] = [];
  const rows: Member[] = [];
  for (let i = 0; i < gids.length; i += 90) {
    const ids = gids.slice(i, i + 90);
    const [g, m] = await env.DB.batch([
      env.DB.prepare(`SELECT id, name, about, photo_ver, created_by, created_at, edit_info, send_messages, slow, community_id FROM groups WHERE id IN (${ids.map(() => '?').join(',')})`).bind(...ids),
      env.DB.prepare(
        `SELECT gm.group_id, gm.user_id AS id, gm.role, gm.tag, gm.tag_color, gm.identity, u.name, u.phone, u.username, u.photo_ver, k.x25519, i.name AS as_name, i.photo_ver AS as_ver
           FROM group_members gm JOIN users u ON u.id = gm.user_id
           LEFT JOIN user_keys k ON k.user_id = gm.user_id
           LEFT JOIN identities i ON i.user_id = gm.user_id AND i.kind = gm.identity
          WHERE gm.group_id IN (${ids.map(() => '?').join(',')}) ORDER BY gm.added_at`,
      ).bind(...ids),
    ]);
    groups.push(...(g.results as Record<string, unknown>[]));
    rows.push(...(m.results as Member[]));
  }
  const chose = (x: Member) => x.id !== viewer && (x.identity === 'main' || !!x.as_name);
  const [faces, number, photoOk] = await Promise.all([facesFor(env, rows.map((x) => x.id), viewer), numbersFor(env, rows.map((x) => x.id), viewer), photoAllowed(env, rows.filter(chose).map((x) => x.id), viewer)]);
  const byGroup = new Map<string, unknown[]>();
  for (const x of rows) {
    const { group_id, identity, as_name, as_ver, ...rest } = x;
    const face = faces.get(x.id);
    // `name` is what the viewer sees of them anyway; `as` is how they chose to appear in this group.
    const seen = {
      ...rest,
      phone: number(x.id) ? x.phone : '',
      // The username is the same everywhere and may give the real name away.
      username: face || (chose(x) && identity !== 'main') ? null : x.username,
      ...(face ? { name: face.name, photo_ver: face.photo_ver } : {}),
      ...(chose(x) ? { as: { name: identity === 'main' ? x.name : as_name, photo_ver: photoOk(x.id) ? (identity === 'main' ? x.photo_ver : as_ver) : 0 } } : {}),
    };
    byGroup.set(group_id, [...(byGroup.get(group_id) ?? []), seen]);
  }
  return groups.map((g) => ({ ...g, members: byGroup.get(g.id as string) ?? [] }));
}

const info = async (env: Env, gid: string, viewer: string) => (await infos(env, [gid], viewer))[0] ?? null;

/** Tell members (and anyone just removed) that the group changed. Stored, so offline phones get it too. */
export async function groupEvent(env: Env, gid: string, ev: Record<string, unknown>, extra: string[] = []) {
  const ids = new Set([...(await memberIds(env, gid)), ...extra]);
  await deliverMany(env, [...ids].map((to) => ({ to, event: { type: 'group', group: gid, ...ev } })));
}

/** Real people who may be added by `me`: nobody across a block, nor those who haven't accepted their message request. */
export async function addable(env: Env, ids: string[], me: string) {
  const out: string[] = [];
  for (let i = 0; i < ids.length; i += 90) {
    const chunk = ids.slice(i, i + 90);
    const r = await env.DB.prepare(`SELECT id FROM users WHERE id IN (${chunk.map(() => '?').join(',')}) AND NOT EXISTS (SELECT 1 FROM dm_requests r WHERE r.user_id = users.id AND r.from_id = ? AND r.ok = 0) AND NOT EXISTS (SELECT 1 FROM blocks b WHERE (b.user_id = users.id AND b.blocked_id = ?) OR (b.user_id = ? AND b.blocked_id = users.id))`).bind(...chunk, me, me, me).all<{ id: string }>();
    out.push(...r.results.map((x) => x.id));
  }
  return out;
}

export async function groupRoute(c: Ctx, me: Me, m: string, p: string): Promise<Response | null> {
  const env = c.env;
  // Tell members after replying, so the app doesn't wait for every member's delivery.
  const bg = (pr: Promise<unknown>) => (c.later ? c.later(pr) : pr);
  const t = now();

  if (m === 'POST' && p === '/v1/groups') {
    const b = await readJson<{ name: string; members: string[] }>(c.req);
    const name = String(b.name ?? '').trim().slice(0, 100);
    if (!name) throw new HttpError(400, 'GROUP_NAME_REQUIRED', 'Give the group a name.');
    await limit(env, 'group', me.id, 20, 3600);
    const wanted = [...new Set((Array.isArray(b.members) ? b.members : []).map(String))].filter((x) => x !== me.id);
    if (!wanted.length) throw new HttpError(400, 'NO_MEMBERS', 'Add at least one member.');
    if (wanted.length + 1 > MAX_MEMBERS) throw new HttpError(400, 'TOO_MANY_MEMBERS', `Groups can have up to ${MAX_MEMBERS} members.`);
    const members = await addable(env, wanted, me.id);
    const id = randomId();
    const stmts = [
      env.DB.prepare('INSERT INTO groups (id, name, created_by, created_at) VALUES (?,?,?,?)').bind(id, name, me.id, t),
      env.DB.prepare('INSERT INTO group_members (group_id, user_id, role, added_at) VALUES (?,?,?,?)').bind(id, me.id, 'admin', t),
      ...members.map((u) => env.DB.prepare('INSERT INTO group_members (group_id, user_id, role, added_at) VALUES (?,?,?,?)').bind(id, u, 'member', t)),
    ];
    for (let i = 0; i < stmts.length; i += 50) await env.DB.batch(stmts.slice(i, i + 50));
    await groupEvent(env, id, { action: 'created', actor: me.id, targets: members, name });
    return json({ group: await info(env, id, me.id) });
  }

  if (m === 'GET' && p === '/v1/groups') {
    const r = await env.DB.prepare('SELECT group_id FROM group_members WHERE user_id = ?').bind(me.id).all<{ group_id: string }>();
    return json({ groups: await infos(env, r.results.map((x) => x.group_id), me.id) });
  }

  const g = p.match(/^\/v1\/groups\/([\w-]+)(\/.*)?$/);
  if (!g) return null;
  const gid = g[1];
  const rest = g[2] ?? '';
  const mine = await membership(env, gid, me.id);
  if (!mine) throw new HttpError(404, 'NOT_IN_GROUP', "You're no longer in this group.");
  const admin = mine.role === 'admin';
  const settings = (await env.DB.prepare('SELECT edit_info, send_messages, slow FROM groups WHERE id = ?').bind(gid).first<{ edit_info: string; send_messages: string; slow: number }>())!;
  const canEdit = admin || settings.edit_info === 'all';

  if (m === 'GET' && rest === '') return json({ group: await info(env, gid, me.id) });

  if (m === 'PATCH' && rest === '') {
    if (!canEdit) throw new HttpError(403, 'ADMIN_ONLY', 'Only admins can edit this group\'s info.');
    const b = await readJson<{ name?: string; about?: string }>(c.req);
    if (b.name !== undefined) {
      const name = String(b.name).trim().slice(0, 100);
      if (!name) throw new HttpError(400, 'GROUP_NAME_REQUIRED', 'Give the group a name.');
      await env.DB.prepare('UPDATE groups SET name = ? WHERE id = ?').bind(name, gid).run();
      bg(groupEvent(env, gid, { action: 'renamed', actor: me.id, name }));
    }
    if (b.about !== undefined) {
      await env.DB.prepare('UPDATE groups SET about = ? WHERE id = ?').bind(String(b.about).slice(0, 500), gid).run();
      bg(groupEvent(env, gid, { action: 'about', actor: me.id }));
    }
    return json({ group: await info(env, gid, me.id) });
  }

  if (m === 'PATCH' && rest === '/settings') {
    if (!admin) throw new HttpError(403, 'ADMIN_ONLY', 'Only admins can change group settings.');
    const b = await readJson<{ editInfo?: string; sendMessages?: string; slow?: number }>(c.req);
    if (b.slow !== undefined && [0, 10, 30, 60, 300, 3600].includes(Number(b.slow))) {
      await env.DB.prepare('UPDATE groups SET slow = ? WHERE id = ?').bind(Number(b.slow), gid).run();
      bg(groupEvent(env, gid, { action: 'slow', actor: me.id, value: Number(b.slow) }));
    }
    if (b.editInfo === 'all' || b.editInfo === 'admins') {
      await env.DB.prepare('UPDATE groups SET edit_info = ? WHERE id = ?').bind(b.editInfo, gid).run();
      bg(groupEvent(env, gid, { action: 'edit_info', actor: me.id, value: b.editInfo }));
    }
    if (b.sendMessages === 'all' || b.sendMessages === 'admins') {
      await env.DB.prepare('UPDATE groups SET send_messages = ? WHERE id = ?').bind(b.sendMessages, gid).run();
      bg(groupEvent(env, gid, { action: 'send_messages', actor: me.id, value: b.sendMessages }));
    }
    return json({ group: await info(env, gid, me.id) });
  }

  if (m === 'DELETE' && rest === '/photo') {
    if (!canEdit) throw new HttpError(403, 'ADMIN_ONLY', 'Only admins can edit this group\'s info.');
    await env.DB.prepare('UPDATE groups SET photo = NULL, photo_ver = 0 WHERE id = ?').bind(gid).run();
    bg(groupEvent(env, gid, { action: 'photo_removed', actor: me.id }));
    return json({ ok: true });
  }

  if (m === 'PUT' && rest === '/photo') {
    if (!canEdit) throw new HttpError(403, 'ADMIN_ONLY', 'Only admins can edit this group\'s info.');
    const b = await readJson<{ photo: string }>(c.req);
    const photo = String(b.photo ?? '');
    if (photo.length < 100 || photo.length > 1_200_000) throw new HttpError(413, 'PHOTO_TOO_LARGE', 'This photo is too large.');
    await env.DB.prepare('UPDATE groups SET photo = ?, photo_ver = photo_ver + 1 WHERE id = ?').bind(photo, gid).run();
    bg(groupEvent(env, gid, { action: 'photo', actor: me.id }));
    const v = await env.DB.prepare('SELECT photo_ver FROM groups WHERE id = ?').bind(gid).first<{ photo_ver: number }>();
    return json({ ok: true, ver: v?.photo_ver ?? 1 });
  }

  if (m === 'GET' && rest === '/photo') {
    const r = await env.DB.prepare('SELECT photo, photo_ver FROM groups WHERE id = ?').bind(gid).first<{ photo: string | null; photo_ver: number }>();
    if (!r?.photo) throw new HttpError(404, 'NO_PHOTO');
    return json({ photo: r.photo, ver: r.photo_ver });
  }

  if (m === 'POST' && rest === '/members') {
    if (!admin) throw new HttpError(403, 'ADMIN_ONLY', 'Only group admins can add members.');
    const b = await readJson<{ add: string[] }>(c.req);
    const current = new Set(await memberIds(env, gid));
    const add = (await addable(env, [...new Set((b.add ?? []).map(String))], me.id)).filter((u) => !current.has(u));
    if (current.size + add.length > MAX_MEMBERS) throw new HttpError(400, 'TOO_MANY_MEMBERS', `Groups can have up to ${MAX_MEMBERS} members.`);
    if (add.length) {
      await env.DB.batch(add.flatMap((u) => [
        env.DB.prepare('INSERT OR IGNORE INTO group_members (group_id, user_id, role, added_at, welcome_due) VALUES (?1,?2,?3,?4,(SELECT welcome_on FROM groups WHERE id = ?1))').bind(gid, u, 'member', t),
        env.DB.prepare('DELETE FROM group_removed WHERE group_id = ? AND user_id = ?').bind(gid, u),
      ]));
      bg(groupEvent(env, gid, { action: 'added', actor: me.id, targets: add }));
      bg(addToAnnouncements(env, gid, add, me.id));
    }
    return json({ group: await info(env, gid, me.id) });
  }

  const mm = rest.match(/^\/members\/([\w-]+)$/);
  if (m === 'DELETE' && mm) {
    const target = mm[1];
    const leaving = target === me.id;
    if (!leaving && !admin) throw new HttpError(403, 'ADMIN_ONLY', 'Only group admins can remove members.');
    const gone = await env.DB.prepare('DELETE FROM group_members WHERE group_id = ? AND user_id = ?').bind(gid, target).run();
    if (!leaving && gone.meta.changes) await env.DB.prepare('INSERT OR IGNORE INTO group_removed (group_id, user_id) VALUES (?,?)').bind(gid, target).run();
    // Keep at least one admin.
    const left = await env.DB.prepare("SELECT user_id, role FROM group_members WHERE group_id = ? ORDER BY added_at").bind(gid).all<{ user_id: string; role: string }>();
    if (left.results.length && !left.results.some((x) => x.role === 'admin')) {
      await env.DB.prepare("UPDATE group_members SET role = 'admin' WHERE group_id = ? AND user_id = ?").bind(gid, left.results[0].user_id).run();
    }
    bg(groupEvent(env, gid, { action: leaving ? 'left' : 'removed', actor: me.id, targets: [target] }, [target]));
    return json({ ok: true });
  }

  // "Founder", "CA": shown next to their name in this group.
  const tg = rest.match(/^\/members\/([\w-]+)\/tag$/);
  if (m === 'PUT' && tg) {
    if (!admin) throw new HttpError(403, 'ADMIN_ONLY', 'Only group admins can give tags.');
    const b = await readJson<{ tag?: string; color?: number }>(c.req);
    const tag = String(b.tag ?? '').replace(/\s+/g, ' ').trim().slice(0, 20);
    const color = Math.max(0, Math.min(9, Math.floor(Number(b.color) || 0)));
    const r = await env.DB.prepare('UPDATE group_members SET tag = ?, tag_color = ? WHERE group_id = ? AND user_id = ?').bind(tag || null, color, gid, tg[1]).run();
    if (!r.meta.changes) throw new HttpError(404, 'NOT_A_MEMBER');
    bg(groupEvent(env, gid, { action: 'tag', actor: me.id, targets: [tg[1]] }));
    return json({ group: await info(env, gid, me.id) });
  }

  // The welcome: admins write it, and only who has just joined gets it, once.
  if (rest === '/welcome') {
    const w = (await env.DB.prepare('SELECT welcome, welcome_on, welcome_about FROM groups WHERE id = ?').bind(gid).first<{ welcome: string | null; welcome_on: number; welcome_about: number }>())!;
    if (m === 'PUT') {
      if (!admin) throw new HttpError(403, 'ADMIN_ONLY', 'Only admins can change the welcome message.');
      const b = await readJson<{ on?: boolean; text?: string; about?: boolean }>(c.req);
      const text = String(b.text ?? '').trim().slice(0, 1000);
      if (b.on && !text) throw new HttpError(400, 'EMPTY', 'Write a welcome message first.');
      await env.DB.prepare('UPDATE groups SET welcome = ?, welcome_on = ?, welcome_about = ? WHERE id = ?').bind(text || null, b.on ? 1 : 0, b.about === false ? 0 : 1, gid).run();
      return json({ on: !!b.on, message: text, about: b.about !== false });
    }
    if (m === 'GET') {
      const due = !!(await env.DB.prepare('SELECT 1 FROM group_members WHERE group_id = ? AND user_id = ? AND welcome_due = 1').bind(gid, me.id).first()) && !!w.welcome_on && !!w.welcome;
      if (!admin && !due) return json({ due: false });
      return json({ due, on: !!w.welcome_on, message: w.welcome ?? '', about: !!w.welcome_about });
    }
    if (m === 'DELETE') {
      // Their phone has it.
      await env.DB.prepare('UPDATE group_members SET welcome_due = 0 WHERE group_id = ? AND user_id = ?').bind(gid, me.id).run();
      return json({ ok: true });
    }
    return null;
  }

  if (rest === '/links' || rest.startsWith('/links/')) {
    if (!admin) throw new HttpError(403, 'ADMIN_ONLY', 'Only group admins can use invite links.');
    if (m === 'POST' && rest === '/links') {
      const b = await readJson<{ seconds?: number; max?: number }>(c.req);
      const seconds = Math.floor(Number(b.seconds) || 0);
      const max = Math.floor(Number(b.max) || 0);
      if (seconds < 0 || seconds > 366 * 86400 || max < 0 || max > MAX_MEMBERS) throw new HttpError(400, 'BAD_LINK');
      await limit(env, 'glink', me.id, 30, 3600);
      const n = await env.DB.prepare('SELECT COUNT(*) AS n FROM group_links WHERE group_id = ? AND off = 0 AND (expires_at IS NULL OR expires_at > ?)').bind(gid, t).first<{ n: number }>();
      if ((n?.n ?? 0) >= 20) throw new HttpError(400, 'TOO_MANY_LINKS', 'This group has 20 links already. Turn one off first.');
      await env.DB.prepare('INSERT INTO group_links (code, group_id, by_user, created_at, expires_at, max_uses) VALUES (?,?,?,?,?,?)')
        .bind(randomId(12), gid, me.id, t, seconds ? t + seconds * 1000 : null, max || null)
        .run();
      return json({ links: await linksOf(env, gid) });
    }
    if (m === 'GET' && rest === '/links') return json({ links: await linksOf(env, gid) });
    const one = rest.match(/^\/links\/([\w-]+)$/);
    if (m === 'DELETE' && one) {
      // First it stops working; once it has, it leaves the list.
      const off = await env.DB.prepare('UPDATE group_links SET off = 1 WHERE code = ? AND group_id = ? AND off = 0 AND (expires_at IS NULL OR expires_at > ?) AND (max_uses IS NULL OR uses < max_uses)').bind(one[1], gid, t).run();
      if (!off.meta.changes) {
        await env.DB.batch([
          env.DB.prepare('DELETE FROM group_link_joins WHERE code IN (SELECT code FROM group_links WHERE code = ? AND group_id = ?)').bind(one[1], gid),
          env.DB.prepare('DELETE FROM group_links WHERE code = ? AND group_id = ?').bind(one[1], gid),
        ]);
      }
      return json({ links: await linksOf(env, gid) });
    }
    return null;
  }

  const am = rest.match(/^\/admins\/([\w-]+)$/);
  if ((m === 'POST' || m === 'DELETE') && am) {
    if (!admin) throw new HttpError(403, 'ADMIN_ONLY', 'Only group admins can change admins.');
    if (!(await membership(env, gid, am[1]))) throw new HttpError(404, 'NOT_A_MEMBER');
    await env.DB.prepare('UPDATE group_members SET role = ? WHERE group_id = ? AND user_id = ?').bind(m === 'POST' ? 'admin' : 'member', gid, am[1]).run();
    bg(groupEvent(env, gid, { action: m === 'POST' ? 'admin' : 'unadmin', actor: me.id, targets: [am[1]] }));
    return json({ ok: true });
  }

  // Encrypted message, one sealed copy per member (fan-out).
  if (m === 'POST' && rest === '/messages') {
    const b = await readJson<{ msgId: string; bodies: Record<string, string>; silent?: boolean; control?: boolean }>(c.req);
    // "Only admins can send messages" (control messages like votes/receipts still go through).
    if (settings.send_messages === 'admins' && !admin && !b.control) {
      throw new HttpError(403, 'ADMINS_ONLY_MESSAGES', 'Only admins can send messages to this group.');
    }
    const msgId = messageId(b.msgId);
    await limit(env, 'gmsg', me.id, 120, 60);
    const slow = admin ? 0 : settings.slow;
    // Checked and noted in one step. The same message again (a member's new key) doesn't count.
    if (slow > 0 && !b.control) {
      const ok = await env.DB.prepare('UPDATE group_members SET last_msg_at = ?1, last_msg_id = ?2 WHERE group_id = ?3 AND user_id = ?4 AND (last_msg_at IS NULL OR last_msg_at <= ?5 OR last_msg_id = ?2) RETURNING user_id')
        .bind(t, msgId, gid, me.id, t - slow * 1000 + 1500)
        .first();
      if (!ok) throw new HttpError(429, 'SLOW_MODE', 'Slow mode is on in this group. Please wait a little before the next message.');
    }
    const members = new Set(await memberIds(env, gid));
    const name = (await env.DB.prepare('SELECT name FROM groups WHERE id = ?').bind(gid).first<{ name: string }>())?.name ?? 'Group';
    // Only a control message gets this far from a non-admin here; flag it so apps never show it as chat.
    const ctl = !admin && (settings.send_messages === 'admins' || (slow > 0 && b.control === true));
    const sealed = Object.entries(b.bodies ?? {}).filter(([u, body]) => u !== me.id && members.has(u) && typeof body === 'string' && body.length < 64 * 1024);
    // Asked at the same time as the message goes out.
    const nameJob = !b.silent && !ctl && pushConfigured(env) ? shownNames(env, me, gid) : null;
    nameJob?.catch(() => {});
    const sent = await deliverMany(
      env,
      sealed.map(([to, body]) => ({ to, event: { type: 'msg', from: me.id, group: gid, msgId, body, ...(b.silent ? { silent: true } : {}), ...(ctl ? { ctl: true } : {}) } })),
    );
    const at = sent[0]?.at ?? t;
    if (!b.silent && !ctl && pushConfigured(env)) {
      bg(
        (async () => {
          const names = await nameJob!;
          const bodies = new Map(sealed);
          const to = (list: typeof sent) =>
            list.map((x) => {
              const sender = names(x.to);
              const body = bodies.get(x.to)!;
              return { user: x.to, title: name, ev: x.id, body: `${sender}: New message`, data: { sender, body: body.length < 3000 ? body : '' } };
            });
          if (sent.length <= 60) {
            await Promise.all(
              to(sent).map((x, i) => tellHub(env, x.user, { ev: { id: x.ev, at }, live: sent[i].live, note: { title: x.title, body: x.body, data: { type: 'msg', chat: gid, group: gid, from: me.id, msgId, ...x.data } } })),
            );
            return;
          }
          // Too many for one go: the queue, piece by piece.
          const job = { t: 'notify' as const, body: 'New message', data: { type: 'msg', chat: gid, group: gid, from: me.id, msgId } };
          await enqueue(env, [{ ...job, sure: true, to: to(sent.filter((x) => !x.live)) }]);
          await enqueue(env, [{ ...job, to: to(sent.filter((x) => x.live)) }], ACK_MS);
        })(),
      );
    }
    return json({ ok: true, at });
  }

  // Split Identity: how I appear to everyone here.
  if (m === 'PUT' && rest === '/identity') {
    const b = await readJson<{ kind: string | null }>(c.req);
    const kind = b.kind == null ? null : String(b.kind);
    if (kind !== null && kind !== 'main' && !(await env.DB.prepare("SELECT 1 FROM identities WHERE user_id = ? AND kind = ? AND kind != 'unknown'").bind(me.id, kind).first())) {
      throw new HttpError(400, 'NO_IDENTITY', 'Set up this identity first.');
    }
    await env.DB.prepare('UPDATE group_members SET identity = ? WHERE group_id = ? AND user_id = ?').bind(kind, gid, me.id).run();
    bg(groupEvent(env, gid, { action: 'identity', actor: me.id }));
    return json({ ok: true });
  }

  // The photo someone shows in this group.
  const mp = rest.match(/^\/members\/([\w-]+)\/photo$/);
  if (m === 'GET' && mp) {
    const x = await env.DB.prepare(
      `SELECT gm.identity, u.photo AS main, u.photo_ver AS main_ver, i.photo, i.photo_ver FROM group_members gm JOIN users u ON u.id = gm.user_id
         LEFT JOIN identities i ON i.user_id = gm.user_id AND i.kind = gm.identity WHERE gm.group_id = ? AND gm.user_id = ?`,
    )
      .bind(gid, mp[1])
      .first<{ identity: string | null; main: string | null; main_ver: number; photo: string | null; photo_ver: number | null }>();
    const photo = x?.identity === 'main' ? x.main : x?.identity ? x.photo : null;
    if (!x || !photo || !(await allowed(env, mp[1], me.id, (await privacyOf(env, mp[1])).photo))) throw new HttpError(404, 'NO_PHOTO');
    return json({ photo, ver: x.identity === 'main' ? x.main_ver : x.photo_ver });
  }

  if (m === 'POST' && rest === '/typing') {
    const ids = (await memberIds(env, gid)).filter((u) => u !== me.id);
    // Older apps send no body, and would take any 'typing' for a start: the stop has a name of its own.
    const b = (await c.req.json().catch(() => ({}))) as { typing?: boolean };
    await Promise.all(ids.map((u) => push(env, u, { type: b?.typing === false ? 'typing_stop' : 'typing', from: me.id, group: gid, typing: b?.typing !== false })));
    return json({ ok: true });
  }

  return null;
}


async function linksOf(env: Env, gid: string) {
  const [l, j] = await env.DB.batch([
    env.DB.prepare('SELECT code, created_at, expires_at, max_uses, uses, off FROM group_links WHERE group_id = ? ORDER BY created_at DESC LIMIT 50').bind(gid),
    env.DB.prepare('SELECT x.code, x.user_id, x.at FROM group_link_joins x JOIN group_links l ON l.code = x.code WHERE l.group_id = ? ORDER BY x.at DESC LIMIT 1000').bind(gid),
  ]);
  const joins = j.results as { code: string; user_id: string; at: number }[];
  return (l.results as { code: string }[]).map((x) => ({ ...x, joined: joins.filter((y) => y.code === x.code).map((y) => ({ id: y.user_id, at: y.at })) }));
}

/** Someone opened an invite link: what group it is, and joining it. */
export async function joinRoute(c: Ctx, me: Me, m: string, code: string): Promise<Response | null> {
  const env = c.env;
  const t = now();
  await limit(env, 'gjoin', me.id, 40, 600);
  const dead = () => new HttpError(410, 'LINK_OVER', 'This link is no longer active. Ask an admin of the group for a new one.');
  const l = await env.DB.prepare(
    `SELECT l.group_id, l.off, l.expires_at, l.max_uses, l.uses, g.name, g.about, g.photo, (SELECT COUNT(*) FROM group_members WHERE group_id = g.id) AS members,
            EXISTS(SELECT 1 FROM group_members WHERE group_id = g.id AND user_id = ?) AS mine, EXISTS(SELECT 1 FROM group_removed WHERE group_id = g.id AND user_id = ?) AS removed
       FROM group_links l JOIN groups g ON g.id = l.group_id WHERE l.code = ?`,
  )
    .bind(me.id, me.id, code)
    .first<{ group_id: string; off: number; expires_at: number | null; max_uses: number | null; uses: number; name: string; about: string; photo: string | null; members: number; mine: number; removed: number }>();
  if (!l) throw dead();
  const gid = l.group_id;
  if (!l.mine) {
    if (l.off || (l.expires_at && l.expires_at <= t) || (l.max_uses && l.uses >= l.max_uses) || !l.members) throw dead();
    if (l.removed) throw new HttpError(403, 'REMOVED', "You can't join because an admin removed you from this group.");
    if (l.members >= MAX_MEMBERS) throw new HttpError(400, 'TOO_MANY_MEMBERS', 'This group is full.');
  }
  if (m === 'GET') return json({ group: { id: gid, name: l.name, about: l.about, members: l.members, photo: l.photo, joined: !!l.mine } });
  if (m !== 'POST') return null;
  if (!l.mine) {
    // Takes a place in one step, so two people can't both get the last one.
    const place = await env.DB.prepare(
      'UPDATE group_links SET uses = uses + 1 WHERE code = ?1 AND off = 0 AND (expires_at IS NULL OR expires_at > ?2) AND (max_uses IS NULL OR uses < max_uses) RETURNING code',
    )
      .bind(code, t)
      .first();
    if (!place) throw dead();
    const r = await env.DB.prepare(
      `INSERT OR IGNORE INTO group_members (group_id, user_id, role, added_at, welcome_due) SELECT ?1, ?2, 'member', ?3, (SELECT welcome_on FROM groups WHERE id = ?1) WHERE (SELECT COUNT(*) FROM group_members WHERE group_id = ?1) < ?4`,
    )
      .bind(gid, me.id, t, MAX_MEMBERS)
      .run();
    if (r.meta.changes) {
      await env.DB.prepare('INSERT OR REPLACE INTO group_link_joins (code, user_id, at) VALUES (?,?,?)').bind(code, me.id, t).run();
      const tell = Promise.all([groupEvent(env, gid, { action: 'joined', actor: me.id, targets: [me.id] }), addToAnnouncements(env, gid, [me.id], me.id)]);
      c.later ? c.later(tell) : await tell;
    } else {
      await env.DB.prepare('UPDATE group_links SET uses = uses - 1 WHERE code = ?').bind(code).run();
    }
  }
  const g = await info(env, gid, me.id);
  if (!(await membership(env, gid, me.id))) throw new HttpError(400, 'TOO_MANY_MEMBERS', 'This group is full.');
  return json({ group: g });
}

const MAX_COMMUNITY_GROUPS = 20;

/** People added to a community's group also join its announcement group. */
async function addToAnnouncements(env: Env, gid: string, users: string[], actor: string) {
  const g = await env.DB.prepare('SELECT c.announce_id AS a FROM groups g JOIN communities c ON c.id = g.community_id WHERE g.id = ?').bind(gid).first<{ a: string }>();
  if (!g || g.a === gid || !users.length) return;
  const current = new Set(await memberIds(env, g.a));
  const add = users.filter((u) => !current.has(u));
  if (!add.length) return;
  const t = now();
  await env.DB.batch(add.map((u) => env.DB.prepare('INSERT OR IGNORE INTO group_members (group_id, user_id, role, added_at) VALUES (?,?,?,?)').bind(g.a, u, 'member', t)));
  await groupEvent(env, g.a, { action: 'added', actor, targets: add });
}

async function communityView(env: Env, cid: string, me: string) {
  const c = await env.DB.prepare('SELECT * FROM communities WHERE id = ?').bind(cid).first<{ id: string; name: string; about: string; creator: string; announce_id: string }>();
  if (!c) return null;
  const role = await membership(env, c.announce_id, me);
  const gs = await env.DB.prepare(
    `SELECT g.id, g.name, (SELECT COUNT(*) FROM group_members WHERE group_id = g.id) AS members,
            EXISTS(SELECT 1 FROM group_members WHERE group_id = g.id AND user_id = ?) AS joined
       FROM groups g WHERE g.community_id = ? AND g.id != ? ORDER BY g.created_at`,
  )
    .bind(me, cid, c.announce_id)
    .all<{ id: string; name: string; members: number; joined: number }>();
  const inAny = !!role || gs.results.some((g) => g.joined);
  if (!inAny) return null;
  return {
    id: c.id,
    name: c.name,
    about: c.about,
    announce: c.announce_id,
    admin: role?.role === 'admin',
    member: !!role,
    groups: gs.results.map((g) => ({ id: g.id, name: g.name, members: g.members, joined: !!g.joined })),
  };
}

export async function communityRoute(c: Ctx, me: Me, m: string, p: string): Promise<Response | null> {
  const env = c.env;
  const bg = (pr: Promise<unknown>) => (c.later ? c.later(pr) : pr);
  const t = now();

  if (m === 'POST' && p === '/v1/communities') {
    const b = await readJson<{ name: string; about?: string; groups?: string[] }>(c.req);
    const name = String(b.name ?? '').trim().slice(0, 100);
    if (!name) throw new HttpError(400, 'NAME_REQUIRED', 'Give the community a name.');
    await limit(env, 'community', me.id, 10, 3600);
    const gids = [...new Set((b.groups ?? []).map(String))].slice(0, MAX_COMMUNITY_GROUPS);
    for (const g of gids) {
      const r = await membership(env, g, me.id);
      if (r?.role !== 'admin') throw new HttpError(403, 'ADMIN_ONLY', 'You can only add groups where you are an admin.');
      const already = await env.DB.prepare('SELECT community_id FROM groups WHERE id = ?').bind(g).first<{ community_id: string | null }>();
      if (already?.community_id) throw new HttpError(409, 'IN_COMMUNITY', 'One of these groups is already in a community.');
    }
    const people = new Set<string>();
    for (const g of gids) for (const u of await memberIds(env, g)) people.add(u);
    people.delete(me.id);
    const cid = randomId();
    const aid = randomId();
    const about = String(b.about ?? '').slice(0, 500);
    const stmts = [
      env.DB.prepare('INSERT INTO communities (id, name, about, creator, announce_id, created_at) VALUES (?,?,?,?,?,?)').bind(cid, name, about, me.id, aid, t),
      env.DB.prepare("INSERT INTO groups (id, name, about, created_by, created_at, edit_info, send_messages, community_id) VALUES (?,?,?,?,?,'admins','admins',?)").bind(
        aid,
        name,
        'Announcements from the community admins',
        me.id,
        t,
        cid,
      ),
      env.DB.prepare('INSERT INTO group_members (group_id, user_id, role, added_at) VALUES (?,?,?,?)').bind(aid, me.id, 'admin', t),
      ...[...people].map((u) => env.DB.prepare('INSERT INTO group_members (group_id, user_id, role, added_at) VALUES (?,?,?,?)').bind(aid, u, 'member', t)),
      ...gids.map((g) => env.DB.prepare('UPDATE groups SET community_id = ? WHERE id = ?').bind(cid, g)),
    ];
    for (let i = 0; i < stmts.length; i += 50) await env.DB.batch(stmts.slice(i, i + 50));
    await groupEvent(env, aid, { action: 'created', actor: me.id, targets: [...people], name });
    return json({ community: await communityView(env, cid, me.id) });
  }

  if (m === 'GET' && p === '/v1/communities') {
    const r = await env.DB.prepare(
      `SELECT DISTINCT g.community_id AS cid FROM group_members gm JOIN groups g ON g.id = gm.group_id
        WHERE gm.user_id = ? AND g.community_id IS NOT NULL`,
    )
      .bind(me.id)
      .all<{ cid: string }>();
    const out = [];
    for (const x of r.results) {
      const v = await communityView(env, x.cid, me.id);
      if (v) out.push(v);
    }
    return json({ communities: out });
  }

  const mm = p.match(/^\/v1\/communities\/([\w-]+)(\/.*)?$/);
  if (!mm) return null;
  const cid = mm[1];
  const rest = mm[2] ?? '';
  const view = await communityView(env, cid, me.id);
  if (!view) throw new HttpError(404, 'COMMUNITY_NOT_FOUND');

  if (m === 'GET' && rest === '') return json({ community: view });

  // Link one more group (community admin who also admins that group).
  if (m === 'POST' && rest === '/groups') {
    if (!view.admin) throw new HttpError(403, 'ADMIN_ONLY', 'Only community admins can add groups.');
    const b = await readJson<{ groupId: string }>(c.req);
    const gid = String(b.groupId ?? '');
    if ((await membership(env, gid, me.id))?.role !== 'admin') throw new HttpError(403, 'ADMIN_ONLY', 'You can only add groups where you are an admin.');
    const g = await env.DB.prepare('SELECT community_id FROM groups WHERE id = ?').bind(gid).first<{ community_id: string | null }>();
    if (g?.community_id) throw new HttpError(409, 'IN_COMMUNITY', 'This group is already in a community.');
    if (view.groups.length >= MAX_COMMUNITY_GROUPS) throw new HttpError(400, 'TOO_MANY_GROUPS', `A community can have up to ${MAX_COMMUNITY_GROUPS} groups.`);
    await env.DB.prepare('UPDATE groups SET community_id = ? WHERE id = ?').bind(cid, gid).run();
    bg(addToAnnouncements(env, gid, await memberIds(env, gid), me.id));
    return json({ community: await communityView(env, cid, me.id) });
  }

  // Remove a group from the community (it keeps working as a normal group).
  const rg = rest.match(/^\/groups\/([\w-]+)$/);
  if (m === 'DELETE' && rg) {
    if (!view.admin) throw new HttpError(403, 'ADMIN_ONLY', 'Only community admins can remove groups.');
    await env.DB.prepare('UPDATE groups SET community_id = NULL WHERE id = ? AND community_id = ? AND id != ?').bind(rg[1], cid, view.announce).run();
    return json({ community: await communityView(env, cid, me.id) });
  }

  // Community members can join any of its groups.
  const jg = rest.match(/^\/groups\/([\w-]+)\/join$/);
  if (m === 'POST' && jg) {
    if (!view.member) throw new HttpError(403, 'NOT_MEMBER');
    const g = view.groups.find((x) => x.id === jg[1]);
    if (!g) throw new HttpError(404, 'GROUP_NOT_FOUND');
    if (!g.joined) {
      if (g.members >= MAX_MEMBERS) throw new HttpError(400, 'TOO_MANY_MEMBERS', 'This group is full.');
      await env.DB.prepare('INSERT OR IGNORE INTO group_members (group_id, user_id, role, added_at) VALUES (?,?,?,?)').bind(g.id, me.id, 'member', t).run();
      await groupEvent(env, g.id, { action: 'added', actor: me.id, targets: [me.id] });
    }
    return json({ community: await communityView(env, cid, me.id) });
  }
  return null;
}
