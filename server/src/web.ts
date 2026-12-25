import { Env, HttpError, json, readJson, sha256Hex } from './util';
import { blocked, limit } from './safety';
import { chatRoute, deliver } from './chat';

type Context = {req:Request; env:Env; url:URL; later?:(p:Promise<unknown>)=>void};
type Link = {owner:string; device:string; proofs:string; token_hash:string};
function proof(link:Link, id:string):string | undefined {
  const proofs = JSON.parse(link.proofs);
  return Object.hasOwn(proofs,id) ? proofs[id] : undefined;
}
function check(value:unknown):asserts value {
  if (!value) throw new HttpError(400,'BAD_LINK');
}

export async function mobileWeb(c:Context, me:string, parent:string, path:string) {
  const db=c.env.DB;
  if(path==='/v1/web/link') {
    if(c.req.method==='DELETE') {
      await db.prepare('DELETE FROM web_links WHERE owner=?').bind(me).run();
      return json({ok:true});
    }
    if(c.req.method==='GET') {
      return json(await db.prepare('SELECT device FROM web_links WHERE owner=? AND expires=0').bind(me).first() || {});
    }
    check(c.req.method==='POST');
    const b=await readJson<{hash:string;device:string;snapshot:string;self:string}>(c.req);
    check(/^[a-f0-9]{64}$/.test(b.hash) && /^[\w-]{43}$/.test(b.device));
    check(typeof b.snapshot==='string' && b.snapshot.length<8192 && typeof b.self==='string' && b.self.length<2048);
    await db.batch([
      db.prepare('DELETE FROM web_links WHERE owner=?').bind(me),
      db.prepare('INSERT INTO web_links VALUES(?,?,?,?,?,?,0)').bind(b.hash,me,parent,b.device,b.snapshot,JSON.stringify({[me]:b.self}))
    ]);
    return json({ok:true});
  }
  if(path==='/v1/web/chats' && c.req.method==='POST') {
    const b=await readJson<{device:string;rows:{peer:string;box:string;proof?:string}[]}>(c.req);
    const link=await db.prepare('SELECT token_hash FROM web_links WHERE owner=? AND device=? AND parent=? AND expires=0')
      .bind(me,b.device,parent).first<{token_hash:string}>();
    if(!link) throw new HttpError(409,'UNLINKED');
    // Bound a single D1 batch, not the total number of conversations.
    check(Array.isArray(b.rows)&&b.rows.length>0&&b.rows.length<=32);
    await db.batch(b.rows.map(row=>{
      check(typeof row.peer==='string'&&row.peer!==me&&row.peer.length<=256);
      check(typeof row.box==='string'&&row.box.length<=600000);
      check(row.proof===undefined||(typeof row.proof==='string'&&row.proof.length<2048));
      return db.prepare('INSERT OR REPLACE INTO web_chats(link,peer,proof,box) VALUES(?,?,?,?)')
        .bind(link.token_hash,row.peer,row.proof||null,row.box);
    }));
    return json({ok:true});
  }
  check(c.req.method==='POST' && path==='/v1/web/copies');
  const b=await readJson<{peer:string;copies?:{owner:string;device:string;box:string}[]}>(c.req);
  check(typeof b.peer==='string' && b.peer!==me);
  if(await blocked(c.env,me,b.peer)) return json({links:[]});
  const links=(await db.prepare(
    'SELECT l.owner,l.device,l.proofs,l.token_hash,w.proof AS grantBox FROM web_links l JOIN web_chats w ON w.link=l.token_hash '+
    'WHERE l.expires=0 AND w.proof IS NOT NULL AND ((l.owner=? AND w.peer=?) OR (l.owner=? AND w.peer=?))')
    .bind(me,b.peer,b.peer,me).all<Link & {grantBox:string}>()).results;
  if(!b.copies) return json({links:links.map(l=>({owner:l.owner,device:l.device,proof:l.owner===me?proof(l,me):l.grantBox}))});
  await limit(c.env,'webcopy',me,240,60);
  check(Array.isArray(b.copies)&&b.copies.length<=2);
  for(const copy of b.copies) {
    const link=links.find(l=>l.owner===copy.owner && l.device===copy.device);
    if(link && typeof copy.box==='string' && copy.box.length<=32000)
      await db.prepare('INSERT INTO web_events(link,author,box) VALUES(?,?,?)').bind(link.token_hash,me,copy.box).run();
  }
  return json({ok:true});
}

export async function browserWeb(c:Context,path:string) {
  const db=c.env.DB;
  const token=c.req.headers.get('Authorization')||'';
  check(/^Web [a-f0-9]{64}$/.test(token));
  const hash=await sha256Hex(token.slice(4));
  const link=await db.prepare('SELECT owner,device,proofs,token_hash FROM web_links WHERE token_hash=? AND expires=0')
    .bind(hash).first<Link>();
  if(!link) throw new HttpError(401,'UNLINKED');
  if(c.req.method==='DELETE' && path==='/web/session') {
    await db.prepare('DELETE FROM web_links WHERE token_hash=?').bind(hash).run();
    return json({ok:true});
  }
  if(c.req.method==='GET' && path==='/web/session') {
    return json(await db.prepare('SELECT snapshot,x25519 FROM web_links JOIN user_keys ON user_id=owner WHERE token_hash=?').bind(hash).first());
  }
  if(c.req.method==='GET' && (path==='/web/events'||path==='/web/chats')) {
    const after=Number(c.url.searchParams.get('after'));
    check(Number.isSafeInteger(after)&&after>=0);
    if(path==='/web/chats') return json((await db.prepare('SELECT seq,box FROM web_chats WHERE link=? AND seq>? ORDER BY seq LIMIT 12').bind(hash,after).all()).results);
    return json((await db.prepare('SELECT seq,author,box FROM web_events WHERE link=? AND seq>? ORDER BY seq LIMIT 40').bind(hash,after).all()).results);
  }
  check(c.req.method==='POST' && path==='/web/send');
  const b=await readJson<{to:string;msgId:string;body:string;self:string;history:string}>(c.req);
  check(typeof b.to==='string'&&b.to!==link.owner && /^[a-f0-9]{32}$/.test(b.msgId));
  const grant=await db.prepare('SELECT proof FROM web_chats WHERE link=? AND peer=?').bind(hash,b.to).first<{proof:string|null}>();
  check(grant?.proof);
  check([b.body,b.self,b.history].every(x=>typeof x==='string' && x.length>0 && x.length<32000));
  if(c.env.WEB_PREVIEW==='online' && b.to==='@phone'){
    await limit(c.env,'previewtext',link.owner,120,60);
    await deliver(c.env,link.owner,{type:'previewText',msgId:b.msgId,body:b.body});
    await db.prepare('INSERT INTO web_events(link,author,box) VALUES(?,?,?)').bind(hash,'@web',b.history).run();
    return json({ok:true});
  }
  const me=await db.prepare('SELECT id,phone,name,username,about FROM users WHERE id=?').bind(link.owner)
    .first<{id:string;phone:string;name:string;username:string|null;about:string}>();
  check(me);
  const req=new Request(c.req.url,{method:'POST',body:JSON.stringify({to:b.to,msgId:b.msgId,body:b.body})});
  const response=await chatRoute({...c,req},me,'POST','/v1/messages','' ,grant.proof);
  await deliver(c.env,link.owner,{type:'webSent',peer:b.to,msgId:b.msgId,body:b.self,webProof:proof(link,link.owner)});
  await db.prepare('INSERT INTO web_events(link,author,box) VALUES(?,?,?)').bind(hash,'@web',b.history).run();
  return response!;
}
