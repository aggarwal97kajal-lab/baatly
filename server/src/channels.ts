import { isTopic, topicOf } from './topics';
import { push } from './chat';
import { limit } from './safety';
import { enqueue } from './jobs';
import { Env, HttpError, json, now, randomId, readJson } from './util';

type Me = { id: string; name: string; username: string | null };
type Ctx = { req: Request; env: Env; url: URL; later?: (p: Promise<unknown>) => void };
type Ch = { id: string; name: string; description: string; owner: string; followers: number; last_post: number; created_at: number; topic: string };

const pub = (c: Ch, me: string, following: boolean) => ({
  id: c.id,
  name: c.name,
  description: c.description,
  followers: c.followers,
  lastPost: c.last_post,
  mine: c.owner === me,
  following,
  topic: c.topic || topicOf(c.name, c.description),
});

const PAGE = 30;
const CACHE_MS = 30_000;
const cache = new Map<string, { at: number; rows: Ch[] }>();

/** The same list for everybody who browses, so it's kept in memory for half a minute. One more than a page: is there a next one? */
async function topChannels(env: Env, q: string, page: number): Promise<Ch[]> {
  const k = `${page}|${q}`;
  const hit = cache.get(k);
  if (hit && Date.now() - hit.at < CACHE_MS) return hit.rows;
  const rows = (
    await env.DB.prepare('SELECT * FROM channels WHERE instr(lower(name), ?) > 0 OR ? = \'\' ORDER BY followers DESC, last_post DESC, id LIMIT ? OFFSET ?')
      .bind(q, q, PAGE + 1, page * PAGE)
      .all<Ch>()
  ).results;
  if (cache.size > 200) cache.clear();
  cache.set(k, { at: Date.now(), rows });
  return rows;
}

/** Channels without a topic get the one their name speaks of ('other' = looked at, nothing found). A few at a time. */
async function sortChannels(env: Env) {
  const r = await env.DB.prepare("SELECT id, name, description FROM channels WHERE topic = '' LIMIT 50").all<Ch>();
  if (r.results.length) await env.DB.batch(r.results.map((x) => env.DB.prepare('UPDATE channels SET topic = ? WHERE id = ?').bind(topicOf(x.name, x.description) || 'other', x.id)));
}

/**
 * Channels like the ones I follow, or like [of]: what their followers also follow counts most, then the same topic.
 * Only public follows are looked at, never chats.
 */
async function similar(env: Env, me: string, of: string | null, topic: string | null) {
  await sortChannels(env);
  const mine = (await env.DB.prepare('SELECT c.id, c.name, c.topic FROM channel_followers f JOIN channels c ON c.id = f.channel_id WHERE f.user_id = ? ORDER BY f.at DESC LIMIT 100').bind(me).all<Ch>()).results;
  const from = of ? (await env.DB.prepare('SELECT id, name, topic FROM channels WHERE id = ?').bind(of).all<Ch>()).results : mine.slice(0, 20);
  const have = new Set([...mine.map((x) => x.id), ...(of ? [of] : [])]);
  const score = new Map<string, number>();
  const found = new Map<string, Ch>();
  const ids = from.map((x) => x.id);
  if (ids.length) {
    const also = await env.DB.prepare(
      `SELECT c.*, COUNT(DISTINCT b.user_id) AS n
         FROM (SELECT DISTINCT user_id FROM channel_followers WHERE channel_id IN (${ids.map(() => '?').join(',')}) AND user_id != ? LIMIT 500) a
         JOIN channel_followers b ON b.user_id = a.user_id JOIN channels c ON c.id = b.channel_id
        GROUP BY c.id ORDER BY n DESC LIMIT 100`,
    ).bind(...ids, me).all<Ch & { n: number }>();
    for (const { n, ...x } of also.results) {
      found.set(x.id, x);
      score.set(x.id, 3 * Math.log2(1 + n));
    }
  }
  const topics = isTopic(topic) ? [topic] : [...new Set(from.map((x) => x.topic))].filter(isTopic).slice(0, 8);
  if (topics.length) {
    const r = await env.DB.prepare(`SELECT * FROM channels WHERE topic IN (${topics.map(() => '?').join(',')}) ORDER BY followers DESC LIMIT 100`).bind(...topics).all<Ch>();
    for (const x of r.results) found.set(x.id, x);
  }
  // Nothing followed yet: what most people follow.
  if (!of && !isTopic(topic) && found.size < 10) for (const x of (await topChannels(env, '', 0))) if (!found.has(x.id)) found.set(x.id, x);
  const at = (x: Ch) => (score.get(x.id) ?? 0) + (topics.includes(x.topic) ? 2 : 0) + Math.log10(1 + x.followers) + (x.last_post > now() - 14 * 86400_000 ? 0.5 : 0);
  const list = [...found.values()]
    .filter((x) => !have.has(x.id) && x.owner !== me && (!isTopic(topic) || x.topic === topic))
    .sort((a, b) => at(b) - at(a))
    .slice(0, of ? 12 : 40);
  return { channels: list.map((x) => pub(x, me, false)), because: of ? [] : mine.slice(0, 2).map((x) => x.name) };
}

export async function channelRoute(c: Ctx, me: Me, m: string, p: string): Promise<Response | null> {
  const env = c.env;
  const t = now();
  const bg = (x: Promise<unknown>) => (c.later ? c.later(x) : x.catch(() => {}));

  if (m === 'POST' && p === '/v1/channels') {
    const b = await readJson<{ name: string; description?: string; topic?: string }>(c.req);
    const name = String(b.name ?? '').trim().slice(0, 60);
    if (name.length < 2) throw new HttpError(400, 'BAD_NAME', 'Give your channel a name');
    await limit(env, 'channel', me.id, 5, 86400);
    const id = randomId(12);
    const about = String(b.description ?? '').slice(0, 500);
    await env.DB.batch([
      env.DB.prepare('INSERT INTO channels (id, name, description, owner, followers, created_at, topic) VALUES (?,?,?,?,1,?,?)').bind(id, name, about, me.id, t, isTopic(b.topic) ? b.topic : topicOf(name, about)),
      env.DB.prepare('INSERT INTO channel_followers (channel_id, user_id, at) VALUES (?,?,?)').bind(id, me.id, t),
    ]);
    cache.clear();
    const ch = (await env.DB.prepare('SELECT * FROM channels WHERE id = ?').bind(id).first<Ch>())!;
    return json({ channel: pub(ch, me.id, true) });
  }

  if (m === 'GET' && p === '/v1/channels/mine') {
    const r = await env.DB.prepare(
      `SELECT c.*, (SELECT text FROM channel_posts WHERE channel_id = c.id ORDER BY created_at DESC LIMIT 1) AS last_text
       FROM channels c JOIN channel_followers f ON f.channel_id = c.id WHERE f.user_id = ? ORDER BY c.last_post DESC LIMIT 200`,
    ).bind(me.id).all<Ch & { last_text: string | null }>();
    return json({ channels: r.results.map((x) => ({ ...pub(x, me.id, true), lastText: x.last_text ?? '' })) });
  }

  if (m === 'GET' && p === '/v1/channels/explore') {
    const q = (c.url.searchParams.get('q') ?? '').trim().toLowerCase().slice(0, 40);
    const page = Math.min(200, Math.max(0, Number(c.url.searchParams.get('page')) || 0));
    const found = await topChannels(env, q, page);
    const r = { results: found.slice(0, PAGE) };
    const ids = r.results.map((x) => x.id);
    const mine = ids.length
      ? await env.DB.prepare(`SELECT channel_id FROM channel_followers WHERE user_id = ? AND channel_id IN (${ids.map(() => '?').join(',')})`).bind(me.id, ...ids).all<{ channel_id: string }>()
      : { results: [] as { channel_id: string }[] };
    const f = new Set(mine.results.map((x) => x.channel_id));
    return json({ channels: r.results.map((x) => pub(x, me.id, f.has(x.id))), more: found.length > PAGE });
  }

  if (m === 'GET' && p === '/v1/channels/similar') return json(await similar(env, me.id, c.url.searchParams.get('of'), c.url.searchParams.get('topic')));

  const g = p.match(/^\/v1\/channels\/([\w-]+)(?:\/(follow|posts)(?:\/([\w-]+)(?:\/(react))?)?)?$/);
  if (!g) return null;
  const ch = await env.DB.prepare('SELECT * FROM channels WHERE id = ?').bind(g[1]).first<Ch>();
  if (!ch) throw new HttpError(404, 'CHANNEL_NOT_FOUND', 'This channel no longer exists');
  const owner = ch.owner === me.id;
  const [, , sub, postId, react] = g;

  if (m === 'GET' && !sub) {
    const following = !!(await env.DB.prepare('SELECT 1 FROM channel_followers WHERE channel_id = ? AND user_id = ?').bind(ch.id, me.id).first());
    const before = Number(c.url.searchParams.get('before') ?? 0) || t + 1;
    const posts = await env.DB.prepare('SELECT * FROM channel_posts WHERE channel_id = ? AND created_at < ? ORDER BY created_at DESC LIMIT 50')
      .bind(ch.id, before)
      .all<{ id: string; text: string; media: string | null; created_at: number }>();
    const ids = posts.results.map((x) => x.id);
    const reacts = ids.length
      ? await env.DB.prepare(`SELECT post_id, emoji, COUNT(*) AS n, SUM(user_id = ?) AS mine FROM channel_reactions WHERE post_id IN (${ids.map(() => '?').join(',')}) GROUP BY post_id, emoji`)
          .bind(me.id, ...ids)
          .all<{ post_id: string; emoji: string; n: number; mine: number }>()
      : { results: [] as { post_id: string; emoji: string; n: number; mine: number }[] };
    const byPost = new Map<string, { e: string; n: number; mine: boolean }[]>();
    for (const r of reacts.results) {
      const l = byPost.get(r.post_id) ?? [];
      l.push({ e: r.emoji, n: r.n, mine: r.mine > 0 });
      byPost.set(r.post_id, l);
    }
    return json({
      channel: pub(ch, me.id, following),
      posts: posts.results.map((x) => ({ id: x.id, text: x.text, media: x.media ? JSON.parse(x.media) : null, at: x.created_at, reactions: byPost.get(x.id) ?? [] })),
    });
  }

  if (m === 'DELETE' && !sub) {
    if (!owner) throw new HttpError(403, 'NOT_OWNER');
    await env.DB.batch([
      env.DB.prepare('DELETE FROM channel_reactions WHERE post_id IN (SELECT id FROM channel_posts WHERE channel_id = ?)').bind(ch.id),
      env.DB.prepare('DELETE FROM channel_posts WHERE channel_id = ?').bind(ch.id),
      env.DB.prepare('DELETE FROM channel_followers WHERE channel_id = ?').bind(ch.id),
      env.DB.prepare('DELETE FROM channels WHERE id = ?').bind(ch.id),
    ]);
    return json({ ok: true });
  }

  if (sub === 'follow' && (m === 'POST' || m === 'DELETE')) {
    if (m === 'POST') {
      const r = await env.DB.prepare('INSERT OR IGNORE INTO channel_followers (channel_id, user_id, at) VALUES (?,?,?)').bind(ch.id, me.id, t).run();
      if (r.meta.changes) await env.DB.prepare('UPDATE channels SET followers = followers + 1 WHERE id = ?').bind(ch.id).run();
    } else {
      if (owner) throw new HttpError(400, 'OWNER', "You can't unfollow your own channel");
      const r = await env.DB.prepare('DELETE FROM channel_followers WHERE channel_id = ? AND user_id = ?').bind(ch.id, me.id).run();
      if (r.meta.changes) await env.DB.prepare('UPDATE channels SET followers = MAX(0, followers - 1) WHERE id = ?').bind(ch.id).run();
    }
    return json({ ok: true });
  }

  if (sub === 'posts' && m === 'POST' && !postId) {
    if (!owner) throw new HttpError(403, 'NOT_OWNER', 'Only the channel admin can post');
    const b = await readJson<{ text?: string; media?: unknown }>(c.req);
    const text = String(b.text ?? '').slice(0, 4000);
    const media = b.media ? JSON.stringify(b.media).slice(0, 20_000) : null;
    if (!text.trim() && !media) throw new HttpError(400, 'EMPTY');
    await limit(env, 'chpost', me.id, 200, 86400);
    const id = randomId(12);
    await env.DB.batch([
      env.DB.prepare('INSERT INTO channel_posts (id, channel_id, text, media, created_at) VALUES (?,?,?,?,?)').bind(id, ch.id, text, media, t),
      env.DB.prepare('UPDATE channels SET last_post = ? WHERE id = ?').bind(t, ch.id),
    ]);
    // Tell followers who are online (no notification, like WhatsApp channels).
    bg(
      enqueue(env, [{ t: 'channel', channel: ch.id, skip: me.id, after: '' }]),
    );
    return json({ post: { id, text, media: b.media ?? null, at: t, reactions: [] } });
  }

  if (sub === 'posts' && postId && !react && m === 'DELETE') {
    if (!owner) throw new HttpError(403, 'NOT_OWNER');
    await env.DB.batch([
      env.DB.prepare('DELETE FROM channel_reactions WHERE post_id = ?').bind(postId),
      env.DB.prepare('DELETE FROM channel_posts WHERE id = ? AND channel_id = ?').bind(postId, ch.id),
    ]);
    return json({ ok: true });
  }

  if (sub === 'posts' && postId && react && m === 'POST') {
    const b = await readJson<{ emoji?: string | null }>(c.req);
    const e = b.emoji ? String(b.emoji).slice(0, 16) : null;
    if (e) await env.DB.prepare('INSERT INTO channel_reactions (post_id, user_id, emoji) VALUES (?,?,?) ON CONFLICT(post_id, user_id) DO UPDATE SET emoji = excluded.emoji').bind(postId, me.id, e).run();
    else await env.DB.prepare('DELETE FROM channel_reactions WHERE post_id = ? AND user_id = ?').bind(postId, me.id).run();
    return json({ ok: true });
  }
  return null;
}
