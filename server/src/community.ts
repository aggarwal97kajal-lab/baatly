import {Env, HttpError, json, now, randomId, readJson, fromB64url, b64url} from './util';
import {blocked, limit} from './safety';
import {chatRoute, deliver} from './chat';

type Client = {id:string; phone:string; name:string; username:string|null; about:string};
type Context = {env:Env;req:Request;url:URL;later?:(p:Promise<unknown>)=>void};
const valid = (s:unknown,n:number):s is string => typeof s==='string' && s.length===n && /^[\w-]+$/.test(s);
const enc = new TextEncoder();
const bad = () => new HttpError(400,'BAD_RELAY');
export async function enrol(env:Env,sid:string,remove:boolean) {
  if (remove) {
    await env.DB.prepare('DELETE FROM community_links WHERE sid=?').bind(sid).run();
    return json({ok:true});
  }
  const handle=randomId(), secret=randomId(32);
  await env.DB.prepare('INSERT OR REPLACE INTO community_links VALUES(?,?,?)').bind(handle,sid,secret).run();
  return json({handle,secret});
}

// A helper forwards an opaque packet to this one endpoint. It gets neither the
// offline session token nor the capability to query that user's inbox.
export async function exchange(c:Context,helper:string) {
  const {env,req}=c;
  if (Number(req.headers.get('content-length'))>18000) throw bad();
  await limit(env,'helper',helper,60,60);
  const {handle,wire,binding}=await readJson<{handle:string;wire:string;binding:string}>(req);
  if (!valid(handle,22)||!valid(binding,43)||typeof wire!=='string'||wire.length>15000) throw bad();
  const me=await env.DB.prepare(`SELECT u.id,u.name,u.phone,u.username,u.about,l.secret FROM community_links l
    JOIN sessions s ON l.sid=s.id JOIN users u ON u.id=s.user_id WHERE l.handle=?`)
    .bind(handle).first<Client & {secret:string}>();
  if (!me || me.id===helper) throw bad();
  const key=await crypto.subtle.importKey('raw',fromB64url(me.secret),'AES-GCM',false,['encrypt','decrypt']);
  const aad=(side:string)=>enc.encode('baatly-community-v1/'+side+'/'+handle+'/'+binding);
  let input;
  try {
    const buf=fromB64url(wire);
    const clear=await crypto.subtle.decrypt({name:'AES-GCM',iv:buf.slice(0,12),additionalData:aad('request')},key,buf.slice(12));
    input=JSON.parse(new TextDecoder().decode(clear));
  } catch { throw bad(); }
  const t=now();
  if (!input || !valid(input.r,22)||!Number.isSafeInteger(input.at)||Math.abs(t-input.at)>120000) throw bad();
  const claim=async(ref:string)=> (await env.DB.prepare('INSERT OR IGNORE INTO community_log VALUES(?,?,?)')
    .bind(me.id,ref,t).run()).meta.changes>0;
  const undo=async(ref:string)=>env.DB.prepare('DELETE FROM community_log WHERE uid=? AND ref=?').bind(me.id,ref).run();
  if (!await claim('request:'+input.r)) throw bad();
  await limit(env,'community',me.id,36,60);
  let accepted:string|null=null;
  if (input.send) {
    const {to,msgId,body}=input.send;
    if (!valid(to,22)||!valid(msgId,16)||typeof body!=='string'||body.length>6400||!body||to===me.id) throw bad();
    const ref='sent:'+to+':'+msgId;
    if (await claim(ref)) {
      try {
        const message={to,msgId,body,community:true};
        const forwarded=new Request(req.url,{method:'POST',body:JSON.stringify(message)});
        await chatRoute({...c,req:forwarded},me,'POST','/v1/messages','');
      } catch(e) { await undo(ref); throw e; }
    }
    accepted=msgId;
  }
  if (valid(input.ack,22)) {
    const row=await env.DB.prepare('SELECT event FROM inbox WHERE id=? AND to_user=?').bind(input.ack,me.id).first<{event:string}>();
    if (row) {
      const event=JSON.parse(row.event);
      const ref='stored:'+input.ack;
      if ((event.community || event.type==='receipt') && await claim(ref)) {
        try {
          if (event.type==='msg' && !await blocked(env,me.id,event.from)) {
            await deliver(env,event.from,{type:'receipt',from:me.id,msgIds:[event.msgId],status:'delivered'});
          }
        } catch(e) { await undo(ref); throw e; }
      }
    }
  }
  // Leave normal inbox records for ordinary sync and other sessions.
  const rows=await env.DB.prepare(`SELECT i.event,i.id FROM inbox i
    LEFT JOIN community_log l ON l.uid=i.to_user AND l.ref='offer:'||i.id
    WHERE i.to_user=? AND i.created_at>=? AND (l.touched IS NULL OR l.touched<?)
    AND NOT EXISTS (SELECT 1 FROM community_log a WHERE a.uid=i.to_user AND a.ref='stored:'||i.id)
    AND (json_extract(i.event,'$.community')=1 OR (json_extract(i.event,'$.type')='receipt'
      AND json_extract(i.event,'$.group') IS NULL AND json_array_length(i.event,'$.msgIds')=1))
    ORDER BY coalesce(l.touched,0),i.created_at LIMIT 5`)
    .bind(me.id,t-86400000,t-30000).all<{id:string;event:string}>();
  let item=null;
  for (const row of rows.results) {
    const x=JSON.parse(row.event);
    await env.DB.prepare('INSERT OR REPLACE INTO community_log VALUES(?,?,?)').bind(me.id,'offer:'+row.id,t).run();
    if (x.group || x.silent || await blocked(env,me.id,x.from)) continue;
    if (x.type==='msg' && x.community && x.body.length<=6400) {
      item={event:row.id,peer:x.from,id:x.msgId,body:x.body};
    } else if (x.type==='receipt' && valid(x.msgIds[0],16)) {
      item={event:row.id,peer:x.from,id:x.msgIds[0]};
    }
    if (item) break;
  }
  const iv=crypto.getRandomValues(new Uint8Array(12));
  const reply=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:aad('reply')},key,
    enc.encode(JSON.stringify({r:input.r,accepted,item})));
  return json({wire:b64url(Uint8Array.of(...iv,...new Uint8Array(reply)))});
}
