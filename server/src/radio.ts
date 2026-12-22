import {Env, HttpError, json, now, randomId, readJson, sha256Hex} from './util';
import {blocked, limit} from './safety';
import {deliver} from './chat';
import {down, up} from './radio_frame';

type Link = {uid:string; node:string; secret:string; since_ms:number};
// One private gateway per pilot deployment. Operator pre-approves account/node pairs.
function config(env: Env) {
  if (!env.RADIO_CONFIG) throw new HttpError(404,'RADIO_DISABLED');
  const cfg = JSON.parse(env.RADIO_CONFIG) as {token:string; gateway:string; nodes:Record<string,string>};
  if (!/^[0-9a-f]{8}$/.test(cfg.gateway) || !cfg.token || cfg.token.length < 32) throw new HttpError(503,'BAD_CONFIG');
  return cfg;
}
export async function pair(env: Env, uid: string, remove: boolean) {
  if (remove) {
    await env.DB.prepare('DELETE FROM radio_links WHERE uid=?').bind(uid).run();
    return json({ok:true});
  }
  const cfg = config(env);
  const node = cfg.nodes[uid];
  if (!node || !/^[0-9a-f]{8}$/.test(node) || node === cfg.gateway) throw new HttpError(403,'RADIO_NOT_ENROLLED');
  const secret = randomId(32);
  await env.DB.prepare('INSERT INTO radio_links(uid,node,secret,since_ms) VALUES(?,?,?,?) ON CONFLICT(uid) DO UPDATE SET node=excluded.node,secret=excluded.secret,since_ms=excluded.since_ms')
    .bind(uid,node,secret,now()).run();
  return json({secret,gateway:cfg.gateway,node});
}

export async function radio(env: Env, req: Request) {
  const cfg = config(env);
  if (await sha256Hex(req.headers.get('authorization') || '') !== await sha256Hex('Bearer '+cfg.token))
    throw new HttpError(403,'DENIED');
  const {node,frame} = await readJson<{node:string;frame?:string}>(req);
  if (typeof node !== 'string' || !/^[0-9a-f]{8}$/.test(node)) throw new HttpError(400,'BAD_NODE');
  const link = await env.DB.prepare('SELECT * FROM radio_links WHERE node=?').bind(node).first<Link>();
  if (!link || cfg.nodes[link.uid] !== node) return json({});
  const {uid,secret} = link;
  const t = now();
  if (frame !== undefined) {
    let msg;
    try { msg = await up(secret,frame); } catch { throw new HttpError(400,'BAD_FRAME'); }
    if (msg.hello) {
      if (Math.abs(t-msg.timestamp) > 90000) throw new HttpError(400,'STALE_HELLO');
      await env.DB.prepare("INSERT INTO radio_log VALUES(?,'active',?) ON CONFLICT(uid,ref) DO UPDATE SET touched=max(touched,excluded.touched)")
        .bind(uid,msg.timestamp).run();
      return json({ok:true});
    }
    const {peer,id,body} = msg;
    if (peer === uid || await blocked(env,uid,peer)) return json({});
    await limit(env,'radio',uid,30,60);
    if (!await env.DB.prepare('SELECT id FROM users WHERE id=?').bind(peer).first()) return json({});
    const ref = (body ? 'up:' : 'ack:')+peer+':'+id;
    if (!body && !await env.DB.prepare('SELECT 1 FROM radio_log WHERE uid=? AND ref=?')
        .bind(uid,'sent:'+peer+':'+id).first()) return json({});
    const claim = await env.DB.prepare('INSERT OR IGNORE INTO radio_log VALUES(?,?,?)').bind(uid,ref,t).run();
    if (claim.meta.changes) {
      try {
        await deliver(env,peer,body ? {type:'msg',from:uid,msgId:id,body,radio:true}
          : {type:'receipt',from:uid,msgIds:[id],status:'delivered'});
      } catch (e) {
        await env.DB.prepare('DELETE FROM radio_log WHERE uid=? AND ref=?').bind(uid,ref).run();
        throw e;
      }
    }
    return json({ok:true});
  }
  // Never consume the canonical inbox. Reconnection performs normal sync.
  if (!await env.DB.prepare("SELECT 1 FROM radio_log WHERE uid=? AND ref='active' AND touched>?")
      .bind(uid,Math.max(t-180000,link.since_ms-1000)).first()) return json({});
  const rows = await env.DB.prepare(`SELECT i.event,i.id FROM inbox i
    LEFT JOIN radio_log l ON l.uid=i.to_user AND l.ref='try:'||i.id
    WHERE i.to_user=? AND i.created_at BETWEEN ? AND ? AND (l.touched IS NULL OR l.touched<?)
    AND (json_extract(i.event,'$.radio')=1 OR (json_extract(i.event,'$.type')='receipt'
      AND json_extract(i.event,'$.group') IS NULL AND json_array_length(i.event,'$.msgIds')=1 AND l.touched IS NULL))
    AND NOT EXISTS (SELECT 1 FROM radio_log a WHERE a.uid=i.to_user
      AND a.ref='ack:'||json_extract(i.event,'$.from')||':'||json_extract(i.event,'$.msgId'))
    ORDER BY coalesce(l.touched,0),i.created_at LIMIT 12`)
    .bind(uid,Math.max(link.since_ms,t-3600000),t-12000,t-120000).all<{event:string;id:string}>();
  for (const row of rows.results) {
    const ev = JSON.parse(row.event);
    const receipt = ev.type === 'receipt';
    if (ev.group || ev.silent || (receipt ? ev.msgIds?.length !== 1 : ev.type !== 'msg' || !ev.body)) continue;
    const id = receipt ? ev.msgIds[0] : ev.msgId;
    await env.DB.prepare('INSERT OR REPLACE INTO radio_log VALUES(?,?,?)').bind(uid,'try:'+row.id,t).run();
    let wire;
    try { wire = await down(secret,ev.from,id,receipt ? undefined : ev.body); } catch { continue; }
    if (!wire || await blocked(env,uid,ev.from)) continue;
    if (!receipt) await env.DB.prepare('INSERT OR REPLACE INTO radio_log VALUES(?,?,?)').bind(uid,'sent:'+ev.from+':'+id,t).run();
    return json({frame:wire});
  }
  return json({});
}
