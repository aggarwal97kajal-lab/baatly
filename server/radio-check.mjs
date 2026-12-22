// Run with Node 24. Real Worker routing code + SQLite, no live services.
import {registerHooks,stripTypeScriptTypes} from 'node:module';
import {readFileSync} from 'node:fs';
import {DatabaseSync} from 'node:sqlite';
import {createHmac, randomBytes} from 'node:crypto';
import {test} from 'node:test';
import assert from 'node:assert/strict';

registerHooks({
  resolve(name,ctx,next){
    if(name.startsWith('./') && !name.endsWith('.ts')) name+='.ts';
    if (name.startsWith("./")) return {url:new URL(name,ctx.parentURL).href,shortCircuit:true};
    return next(name,ctx);
  },
  load(url,ctx,next){
    if(!url.endsWith('.ts')) return next(url,ctx);
    const name=url.split('/').pop();
    let source;
    if(name==='fcm.ts') source='export const pushConfigured=()=>false,notify=()=>{}';
    else if(name==='privacy.ts') source='export const cleanPrivacy=()=>{},presenceFor=()=>{},publicView=()=>{}';
    else source=stripTypeScriptTypes(readFileSync(new URL(url),'utf8').replace(/import \{ Env, /g,'import { ').replace(/import \{Env,/g,'import {'),{mode:'transform'});
    return {source,format:'module',shortCircuit:true};
  }
});
const {radio,pair}=await import('./src/radio.ts');
const {chatRoute}=await import('./src/chat.ts');
const {down,up}=await import('./src/radio_frame.ts');
const db=new DatabaseSync(':memory:');
db.exec(`CREATE TABLE users(id TEXT PRIMARY KEY);
CREATE TABLE inbox(id TEXT PRIMARY KEY,to_user TEXT,event TEXT,created_at INTEGER);
CREATE TABLE blocks(user_id TEXT,blocked_id TEXT);
CREATE TABLE rate_limits(k TEXT PRIMARY KEY,n INTEGER,expires INTEGER);`);
db.exec(readFileSync(new URL('./migrations/20261222_radio.sql',import.meta.url),'utf8'));
const rand=n=>randomBytes(n).toString('base64url');
const uid=rand(16),peer=rand(16),id=rand(12),node='11111111',token=rand(32);
db.prepare('INSERT INTO users VALUES(?),(?)').run(uid,peer);
const env={
  RADIO_CONFIG:JSON.stringify({token,gateway:'12345678',nodes:{[uid]:node}}),
  HUB:{idFromName:x=>x,get:()=>({fetch:async()=>Response.json({live:0})})},
  DB:{prepare(sql){
    const stmt=db.prepare(sql);
    return {bind(...v){return {
      first:()=>stmt.get(...v),all:()=>({results:stmt.all(...v)}),run:()=>({meta:stmt.run(...v)})};}};
  }}
};
const req=(body,t=token)=>new Request('https://example.org/',{method:'POST',headers:{authorization:'Bearer '+t},body:JSON.stringify(body)});
const exchange=async frame=>(await radio(env,req({node,frame}))).json();
const secret=(await (await pair(env,uid,false)).json()).secret;
const body=JSON.stringify({v:1,e:rand(32),n:rand(12),m:rand(16),c:rand(76)});
const age=()=>db.exec('UPDATE inbox SET created_at=created_at-15000; UPDATE radio_links SET since_ms=since_ms-15000');
function uplink(kind,msg,box,seconds=Date.now()/1000){
  const t=Buffer.alloc(4);t.writeUInt32BE(Math.floor(seconds));
  const plain=Buffer.concat([Buffer.of(kind),t,Buffer.from(peer,'base64url'),Buffer.from(msg,'base64url'),box]);
  return Buffer.concat([plain,createHmac('sha256',Buffer.from(secret,'base64url')).update(plain).digest()]).toString('base64url');
}
const post=async radio=>chatRoute({env,req:req({msgId:id,to:uid,body,radio})},{id:peer},'POST','/v1/messages','');
test('gateway requires credentials and user enrolment',async()=>{
  await assert.rejects(radio(env,req({node},'bad')),e=>e.status===403);
  await assert.rejects(pair(env,peer,false),e=>e.status===403);
});
test('regular attachments do not take the radio route',async()=>{
  await post(false);age();assert.deepEqual(await exchange(),{});
});
test('online to offline, grace period, block list, replay-safe app receipt',async()=>{
  await post(true);assert.deepEqual(await exchange(),{});age();
  assert.deepEqual(await exchange(),{}); // no offline heartbeat
  await exchange(uplink(21,id,Buffer.alloc(0)));
  db.prepare('INSERT INTO blocks VALUES(?,?)').run(uid,peer);
  assert.deepEqual(await exchange(),{});db.exec('DELETE FROM blocks');
  db.exec("UPDATE radio_log SET touched=touched-121000 WHERE ref LIKE 'try:%'");
  const packet=Buffer.from((await exchange()).frame,'base64url');
  assert.equal(packet[0],17);assert.equal(packet.subarray(21,33).toString('base64url'),id);
  assert.deepEqual(await exchange(),{});
  const count=()=>db.prepare('SELECT count(*) n FROM inbox WHERE to_user=?').get(peer).n;
  assert.equal(count(),0);
  const ack=uplink(19,id,Buffer.alloc(0));
  await exchange(ack);await exchange(ack);assert.equal(count(),1);
  const receipt=JSON.parse(db.prepare('SELECT event FROM inbox WHERE to_user=?').get(peer).event);
  assert.equal(receipt.status,'delivered');assert.deepEqual(receipt.msgIds,[id]);
  db.exec("DELETE FROM radio_log WHERE ref LIKE 'try:%'");
  assert.deepEqual(await exchange(),{});
});
test('offline uplink reaches the correct inbox only once',async()=>{
  const mid=rand(12);
  const raw=Buffer.from(await down(secret,peer,mid,body),'base64url');
  const packet=uplink(18,mid,raw.subarray(33,-32));
  await exchange(packet);await exchange(packet);
  const events=db.prepare("SELECT event FROM inbox WHERE to_user=? AND json_extract(event,'$.type')='msg'").all(peer);
  assert.equal(events.length,1);
  const msg=JSON.parse(events[0].event);
  assert.equal(msg.body,body);assert.equal(msg.from,uid);assert.equal(msg.msgId,mid);
});
test('tamper, stale packet, wrong direction and oversize rejected',async()=>{
  const packet=uplink(19,id,Buffer.alloc(0));
  await assert.rejects(up(rand(32),packet));
  await assert.rejects(up(secret,uplink(19,id,Buffer.alloc(0),1)));
  await assert.rejects(up(secret,await down(secret,peer,id)));
  assert.equal(await down(secret,peer,id,JSON.stringify({...JSON.parse(body),c:rand(96)})),null);
});
test('unlink disables further polling',async()=>{
  await pair(env,uid,true);assert.deepEqual(await exchange(),{});
});
