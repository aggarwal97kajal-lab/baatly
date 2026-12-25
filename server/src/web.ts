import { Env, HttpError, json, now, readJson, sha256Hex } from './util';
import { blocked, limit } from './safety';
import { chatRoute, deliver } from './chat';

type Context = {req:Request; env:Env; url:URL; later?:(p:Promise<unknown>)=>void};
type Link = {owner:string; device:string; proofs:string; expires:number; token_hash:string};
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
      return json(await db.prepare('SELECT expires FROM web_links WHERE owner=? AND expires>?').bind(me,now()).first() || {});
    }
    check(c.req.method==='POST');
    const b=await readJson<{hash:string;device:string;snapshot:string;proofs:Record<string,string>;expires:number}>(c.req);
    check(/^[a-f0-9]{64}$/.test(b.hash) && /^[\w-]{43}$/.test(b.device));
    check(Number.isSafeInteger(b.expires) && b.expires>now() && b.expires<=now()+8*3600000+60000);
    check(typeof b.snapshot==='string' && b.snapshot.length<900000 && b.proofs && Object.hasOwn(b.proofs,me));
    check(Object.keys(b.proofs).length<=21 && Object.values(b.proofs).every(x=>typeof x==='string'&&x.length<2048));
    await db.batch([
      db.prepare('DELETE FROM web_links WHERE owner=?').bind(me),
      db.prepare('INSERT INTO web_links VALUES(?,?,?,?,?,?,?)').bind(b.hash,me,parent,b.device,b.snapshot,JSON.stringify(b.proofs),b.expires)
    ]);
    return json({ok:true});
  }
  check(c.req.method==='POST' && path==='/v1/web/copies');
  const b=await readJson<{peer:string;copies?:{owner:string;device:string;box:string}[]}>(c.req);
  check(typeof b.peer==='string' && b.peer!==me);
  if(await blocked(c.env,me,b.peer)) return json({links:[]});
  const links=(await db.prepare('SELECT owner,device,proofs,expires,token_hash FROM web_links WHERE owner IN (?,?) AND expires>?')
    .bind(me,b.peer,now()).all<Link>()).results.filter(l=>proof(l,me)&&proof(l,b.peer));
  if(!b.copies) return json({links:links.map(l=>({owner:l.owner,device:l.device,proof:proof(l,me)}))});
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
  const link=await db.prepare('SELECT owner,device,proofs,expires,token_hash FROM web_links WHERE token_hash=? AND expires>?')
    .bind(hash,now()).first<Link>();
  if(!link) throw new HttpError(401,'UNLINKED');
  if(c.req.method==='DELETE' && path==='/web/session') {
    await db.prepare('DELETE FROM web_links WHERE token_hash=?').bind(hash).run();
    return json({ok:true});
  }
  if(c.req.method==='GET' && path==='/web/session') {
    return json(await db.prepare('SELECT snapshot,expires,x25519 FROM web_links JOIN user_keys ON user_id=owner WHERE token_hash=?').bind(hash).first());
  }
  if(c.req.method==='GET' && path==='/web/events') {
    const after=Number(c.url.searchParams.get('after'));
    check(Number.isSafeInteger(after)&&after>=0);
    return json((await db.prepare('SELECT seq,author,box FROM web_events WHERE link=? AND seq>? ORDER BY seq LIMIT 40').bind(hash,after).all()).results);
  }
  check(c.req.method==='POST' && path==='/web/send');
  const b=await readJson<{to:string;msgId:string;body:string;self:string}>(c.req);
  check(typeof b.to==='string'&&b.to!==link.owner && proof(link,b.to) && /^[a-f0-9]{32}$/.test(b.msgId));
  check([b.body,b.self].every(x=>typeof x==='string' && x.length>0 && x.length<32000));
  const me=await db.prepare('SELECT id,phone,name,username,about FROM users WHERE id=?').bind(link.owner)
    .first<{id:string;phone:string;name:string;username:string|null;about:string}>();
  check(me);
  const req=new Request(c.req.url,{method:'POST',body:JSON.stringify({to:b.to,msgId:b.msgId,body:b.body})});
  const response=await chatRoute({...c,req},me,'POST','/v1/messages','',proof(link,b.to));
  await deliver(c.env,link.owner,{type:'webSent',peer:b.to,msgId:b.msgId,body:b.self,webProof:proof(link,link.owner)});
  return response!;
}
