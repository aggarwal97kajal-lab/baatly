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

// Community phone-to-phone relay uses the same inbox without RADIO_CONFIG.
const community = await import('./src/community.ts');
test('phone relay works with no gateway or radio configuration',async suite=>{
  delete env.RADIO_CONFIG;
  db.exec(`DELETE FROM inbox;
    ALTER TABLE users ADD COLUMN phone TEXT;
    ALTER TABLE users ADD COLUMN name TEXT;
    ALTER TABLE users ADD COLUMN username TEXT;
    ALTER TABLE users ADD COLUMN about TEXT;
    CREATE TABLE sessions(id TEXT PRIMARY KEY,user_id TEXT);`);
  db.exec(readFileSync(new URL('./migrations/20261223_community.sql',import.meta.url),'utf8'));
  const helper=rand(16);
  const setup=async user=>{
    const sid=rand(16);
    db.prepare('INSERT INTO sessions VALUES(?,?)').run(sid,user);
    const {handle,secret}=await (await community.enrol(env,sid,false)).json();
    const key=await crypto.subtle.importKey('raw',Buffer.from(secret,'base64url'),'AES-GCM',false,['encrypt','decrypt']);
    const binding=rand(32);
    const aad=side=>Buffer.from('baatly-community-v1/'+side+'/'+handle+'/'+binding);
    const seal=async input=>{
      const iv=randomBytes(12);
      const blob=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:aad('request')},key,Buffer.from(JSON.stringify(input)));
      return {handle,binding,wire:Buffer.concat([iv,Buffer.from(blob)]).toString('base64url')};
    };
    const relay=async packet=>{
      const result=await community.exchange({env,req:req(packet),url:new URL('https://example.org/')},helper);
      const wire=await result.json();
      assert.deepEqual(Object.keys(wire),['wire']);
      const buf=Buffer.from(wire.wire,'base64url');
      const clear=await crypto.subtle.decrypt({name:'AES-GCM',iv:buf.subarray(0,12),additionalData:aad('reply')},key,buf.subarray(12));
      return JSON.parse(Buffer.from(clear).toString());
    };
    const poll=async fields=>{
      const r=rand(16);
      const reply=await relay(await seal({r,at:Date.now(),...fields}));
      assert.equal(reply.r,r);
      return reply;
    };
    return {poll,seal,relay,sid};
  };
  const a=await setup(uid), b=await setup(peer);
  await suite.test('an attachment or silent event never enters the text queue',async()=>{
    await post(false);
    await chatRoute({env,req:req({to:uid,msgId:rand(12),body,community:true,silent:true})},{id:peer},'POST','/v1/messages','');
    assert.equal((await a.poll()).item,null);
  });
  await suite.test('online sender to offline phone, delivery only after storage ACK',async()=>{
    const msgId=rand(12);
    await chatRoute({env,req:req({to:uid,msgId,body,community:true})},{id:peer},'POST','/v1/messages','');
    const {item}=await a.poll();
    assert.equal(item.body,body);
    assert.equal(item.id,msgId);
    assert.equal((await b.poll()).item,null);
    await a.poll({ack:item.event});
    await a.poll({ack:item.event});
    const receipt=(await b.poll()).item;
    assert.equal(receipt.id,msgId);
    assert.equal(receipt.body,undefined);
    await b.poll({ack:receipt.event});
    assert.equal((await b.poll()).item,null);
  });
  await suite.test('two offline phones exchange texts through helper links; no duplicate after retry',async()=>{
    const send={to:peer,msgId:rand(12),body};
    assert.equal((await a.poll({send})).accepted,send.msgId);
    await a.poll({send});
    const {item}=await b.poll();
    assert.equal(item.id,send.msgId);
    assert.equal(item.peer,uid);
    assert.equal(item.body,body);
    await b.poll({ack:item.event});
    assert.equal((await b.poll()).item,null);
    assert.equal((await a.poll()).item.id,send.msgId);
  });
  await suite.test('channel mismatch, replay and stale request rejected',async()=>{
    const packet=await a.seal({r:rand(16),at:Date.now()});
    await assert.rejects(a.relay({...packet,binding:rand(32)}));
    await a.relay(packet);
    await assert.rejects(a.relay(packet));
    await assert.rejects(a.poll({at:0}));
  });
  await suite.test('blocked chats and oversized packets',async()=>{
    db.prepare('INSERT INTO blocks VALUES(?,?)').run(uid,peer);
    await a.poll({send:{to:peer,msgId:rand(12),body}});
    db.exec('DELETE FROM blocks');
    assert.equal((await b.poll()).item,null);
    await assert.rejects(a.poll({send:{to:peer,msgId:rand(12),body:'x'.repeat(6401)}}));
  });
  await suite.test('links revoked on disable or session removal',async()=>{
    await community.enrol(env,a.sid,true);
    await assert.rejects(a.poll());
    db.prepare('DELETE FROM sessions WHERE id=?').run(b.sid);
    await assert.rejects(b.poll());
  });
});
