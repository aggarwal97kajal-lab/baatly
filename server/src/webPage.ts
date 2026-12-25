import { shell } from './webShell';
import { qrSource } from './webQR';

export function webPage(online=false) {
  const nonce = crypto.randomUUID();
  const html = `<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>BAATLY Web</title>
${shell(nonce,online)}
<script nonce="${nonce}">
${qrSource}
const $=s=>document.querySelector(s), room=$('#room'), form=$('form'), field=$('form input');
const enc=new TextEncoder(), random=n=>crypto.getRandomValues(new Uint8Array(n)), subtle=crypto.subtle;
const hex=b=>Array.from(new Uint8Array(b),x=>x.toString(16).padStart(2,'0')).join('');
const b64=b=>btoa(Array.from(new Uint8Array(b),x=>String.fromCharCode(x)).join('')).replaceAll('+','-').replaceAll('/','_').replaceAll('=','');
const raw=s=>Uint8Array.from(atob(s.replaceAll('-','+').replaceAll('_','/')),c=>c.charCodeAt(0));
const pair=()=>subtle.generateKey('X25519',false,['deriveBits']);
const pub=p=>subtle.exportKey('raw',p.publicKey).then(b64);
async function dh(p,key){
 const publicKey=await subtle.importKey('raw',raw(key),'X25519',false,[]);
 return new Uint8Array(await subtle.deriveBits({name:'X25519',public:publicKey},p.privateKey,256));
}
async function derive(a,b,e,from,to){
 const material=await subtle.importKey('raw',new Uint8Array([...a,...b]),'HKDF',false,['deriveKey']);
 const salt=new Uint8Array([...raw(e),...raw(from),...raw(to)]);
 return subtle.deriveKey({name:'HKDF',hash:'SHA-256',salt,info:enc.encode('baatly-msg-v1')},material,{name:'AES-GCM',length:256},false,['encrypt','decrypt']);
}
async function seal(data,to){
 const temp=await pair(),e=await pub(temp);
 const k=await derive(await dh(temp,to),await dh(identity,to),e,device,to);
 const iv=random(12), out=new Uint8Array(await subtle.encrypt({name:'AES-GCM',iv},k,enc.encode(JSON.stringify(data))));
 return JSON.stringify({v:1,e,n:b64(iv),c:b64(out.slice(0,-16)),m:b64(out.slice(-16))});
}
async function openBox(body,from){
 const box=JSON.parse(body);
 if(box.v!==1)throw Error();
 const k=await derive(await dh(identity,box.e),await dh(identity,from),box.e,from,device);
 const plain=await subtle.decrypt({name:'AES-GCM',iv:raw(box.n)},k,new Uint8Array([...raw(box.c),...raw(box.m)]));
 return JSON.parse(new TextDecoder().decode(plain));
}
let token=hex(random(32)), identity,device,me,phone,after=0,ended=false,active='',rows=[],pending=false;
async function api(path,method='GET',data){
 const r=await fetch('/web/'+path,{method,headers:{Authorization:'Web '+token,'Content-Type':'application/json'},body:JSON.stringify(data),cache:'no-store',keepalive:method==='DELETE',redirect:'error',signal:AbortSignal.timeout(12000)});
 if(!r.ok)throw Error(String(r.status));
 return r.json();
}
// Store the non-exportable CryptoKey via structured clone, never as text.
// Only credentials are persisted locally. Rebuild the view from encrypted data.
async function credentials(action='read'){
 const db=await new Promise((resolve,reject)=>{
  const request=indexedDB.open('baatly-web-v3',1);
  request.onupgradeneeded=()=>request.result.createObjectStore('sessions');
  request.onsuccess=()=>resolve(request.result);
  request.onerror=()=>reject(request.error);
 });
 try{
  return await new Promise((resolve,reject)=>{
   const tx=db.transaction('sessions',action==='read'?'readonly':'readwrite');
   const store=tx.objectStore('sessions');
   const req=store.get('current');
   let result;
   req.onsuccess=()=>{
    result=req.result;
    if(action==='save')store.put({token,identity},'current');
    if(action==='remove'&&result?.token===token)store.delete('current');
   };
   tx.oncomplete=()=>resolve(result);
   tx.onabort=()=>reject(tx.error);
  });
 }finally{db.close()}
}
function stop(message='Logged out'){
 if(ended)return;
 ended=true;
 identity=null;token='';rows=[];room.hidden=true;$('#link').hidden=false;
 $('#refreshQR').hidden=true;$('#code').width=0;$('#code').hidden=true;$('#status').textContent=message;
 $('#retry').hidden=document.body.classList.contains('mobilePair');$('#end').hidden=true;
 if(document.body.classList.contains('mobilePair')){
  $('.steps').replaceChildren();
 }
 $('#log').replaceChildren();$('#list').replaceChildren();$('#title').textContent='';
 field.value=$('#search').value='';
}
async function logout(revoked=false){
 if(ended)return;
 let message='Logged out';
 if(!revoked&&me){
  try{await api('session','DELETE')}
  catch(e){if(e.message!=='401')message='Signed out here. Disconnect this browser on your phone too.'}
 }
 try{await credentials('remove')}catch{message='Clear site data on this browser.'}
 stop(message);
}
$('#retry').onclick=()=>location.reload();$('#end').onclick=()=>logout();
addEventListener('pageshow',e=>{if(e.persisted)location.reload()});
async function connected(d,save){
 phone=d.x25519;
 const snap=await openBox(d.snapshot,phone);
 if(ended||snap.device!==device||snap.version!==3)throw Error();
 me=snap.me;
 if(save&&$('#keep').checked)await credentials('save');
 $('#link').hidden=true;room.hidden=false;$('#code').width=0;
 $('header span').textContent='Syncing chats…';
 return poll();
}
async function start(){
 const saved=await credentials();
 if(saved){
  token=saved.token;identity=saved.identity;device=await pub(identity);
  $('#status').textContent='Restoring your chats…';
  try{return await connected(await api('session'),false)}
  catch(e){if(e.message==='401')return logout(true);throw e}
 }
 identity=await pair();device=await pub(identity);
 const hash=hex(await subtle.digest('SHA-256',enc.encode(token)));
 const qr=new QRCode(0,0);
 const until=Date.now()+120000;
 qr.addData((${online} ? location.origin+'/pair#':'')+'BAATLY3:'+hash+':'+device+':'+until);qr.make();
 const c=$('#code'), g=c.getContext('2d'), n=qr.getModuleCount();
 c.width=c.height=(n+8)*8;g.fillStyle='white';g.fillRect(0,0,c.width,c.height);
 g.fillStyle='#2A211C';
 for(let y=0;y<n;y++)for(let x=0;x<n;x++)if(qr.isDark(y,x))g.fillRect((x+4)*8,(y+4)*8,8,8);
 const mid=c.width/2;
 g.fillStyle='white';g.beginPath();g.arc(mid,mid,28,0,Math.PI*2);g.fill();
 g.strokeStyle='#2A211C';g.lineWidth=4;g.beginPath();g.arc(mid,mid,22,0,Math.PI*2);g.stroke();
 g.fillStyle='#2A211C';g.font='bold 32px sans-serif';g.textAlign='center';g.fillText('B',mid,mid+11);
 $('#status').textContent='QR expires in 2 minutes';
 while(!ended&&Date.now()<until){
  await new Promise(resolve=>setTimeout(resolve,2000));
  if(ended)return;
  let d;
  try{d=await api('session')}catch(e){if(e.message==='401')continue;throw e}
  return connected(d,true);
 }
 stop('QR expired');
}
let chatSeq=0;
async function loadChats(){
 while(!ended){
  const page=await api('chats?after='+chatSeq);
  for(const item of page){
   const row=await openBox(item.box,phone);
   if(ended||row.device!==device)throw Error();
   const index=rows.findIndex(r=>r.id===row.id);
   if(row.removed){
    if(index>=0)rows.splice(index,1);
    if(active===row.id){active='';field.value='';form.hidden=true;$('#log').replaceChildren();$('#title').textContent='Choose a chat';room.classList.toggle('open',false)}
   }else{
    if(index>=0){
     const previous=rows[index];
     const ids=new Set(row.messages.map(m=>m.id));
     row.messages.push(...previous.messages.filter(m=>m.live&&!ids.has(m.id)));
     row.unread=previous.unread;
     rows[index]=row;
    }else rows.push(row);
    if(active===row.id)render();
   }
   chatSeq=item.seq;
  }
  if(page.length||!rows.length)list();
  if(page.length<12)return;
 }
}
async function poll(){
 while(!ended){

  let events;
  try { await loadChats();events=await api('events?after='+after); }
  catch(e){
   if(ended)return;
   if(e.message==='401')return logout(true);
   $('header span').textContent='Reconnecting…';
   await new Promise(resolve=>setTimeout(resolve,5000));
   continue;
  }
  $('header span').textContent='Web · Test account';
  if(ended)return;
  for(const event of events){
   after=event.seq;
   const web=event.author==='@web', mine=web||event.author===me;
   const author=web?device:mine?phone:rows.find(r=>r.id===event.author)?.key;
   if(!author)continue;
   try{
    const m=await openBox(event.box,author);
    const row=rows.find(r=>r.id===(mine?m.to:event.author));
    if(ended||!row||m.from!==(mine?me:event.author)||(!mine&&m.to!==me)||m.device!==device||typeof m.text!=='string')continue;
    if(row.messages.some(x=>x.id===m.id))continue;
    row.messages.push({...m,mine,live:true,status:'sent'});
    if(active===row.id)render();else row.unread=true;
   }catch{}
  }
  if(events.length)list();
  if(events.length<40)await new Promise(resolve=>setTimeout(resolve,3000));
 }
}
const guide=$('#guide');
function showGuide(title,body){
 $('#guide h2').textContent=title;
 $('#guide p').textContent=body;
 guide.showModal();
}
$('#guide button').onclick=()=>guide.close();
$('#appSteps').onclick=()=>showGuide('Link the Android test app','Open BAATLY Online Test and tap Start test account. In Chats, open ⋮ → BAATLY Web → Scan QR code. Scan the code on this computer and confirm the link. Only eligible test chats sync.');
$('#help').onclick=()=>showGuide('Trouble linking?','Use an up-to-date Chrome or Safari browser. Get a new QR if the code has expired. Use your normal camera for a fresh test chat or the online test app for your test account. Never share this code.');
$('#intro').onclick=()=>showGuide('Try a test conversation','Scan with your phone camera and approve only a code you opened yourself. Keep the phone tab open to try messages in both directions. Only test accounts are available here. Use fictional data.');
$('#refreshQR').onclick=()=>location.reload();
let mode='All';
for(const button of document.querySelectorAll('#filters button')){
 button.onclick=()=>{
  mode=button.textContent;
  for(const item of document.querySelectorAll('#filters button'))item.classList.toggle('on',item===button);
  list();
 };
}
$('#findButton').onclick=()=>{
 const find=$('#find');find.hidden=!find.hidden;find.value='';
 if(!find.hidden)find.focus();
 render();
};
$('#find').oninput=()=>render();
$('#smile').onclick=()=>{$('#emoji').hidden=!$('#emoji').hidden};
for(const item of ['😀','😂','🥹','😍','❤️','👍','🙏','🎉','🤝','✨','🔥','😊']){
 const button=document.createElement('button');button.textContent=item;
 button.onclick=()=>{
  if(field.value.length+item.length<=field.maxLength)field.setRangeText(item,field.selectionStart,field.selectionEnd,'end');
  $('#emoji').hidden=true;field.focus();
 };
 $('#emoji').append(button);
}
function initials(name){return Array.from(name.trim())[0]?.toUpperCase()||'B'}
function clock(t){return new Date(t).toLocaleTimeString([],{hour:'2-digit',minute:'2-digit'})}
function list(){
 rows.sort((a,b)=>Number(!!a.archived)-Number(!!b.archived)||(b.messages.at(-1)?.time||0)-(a.messages.at(-1)?.time||0));
 const items=rows.filter(r=>r.name.toLowerCase().includes($('#search').value.trim().toLowerCase())&&
   (mode==='All'||(mode==='Groups'&&r.kind==='Group')||(mode==='Unread'&&r.unread)||(mode==='Archived'&&r.archived)));
 $('#list').replaceChildren(...items.map(r=>{
  const b=document.createElement('button'),avatar=document.createElement('span'),info=document.createElement('span');
  const title=document.createElement('b'),time=document.createElement('time'),subtitle=document.createElement('small');
  const last=r.messages.at(-1);
  avatar.className='avatar';avatar.textContent=initials(r.name);
  info.className='rowtext';title.textContent=r.name;time.textContent=last?clock(last.time):'';
  subtitle.textContent=(r.archived?'Archived · ':'')+(last?(last.mine?'You · ':'')+last.text:r.kind||'Test chat');
  info.append(title,time,subtitle);
  if(r.unread)info.append(document.createElement('i'));
  b.append(avatar,info);b.className=r.id===active?'selected':'';
  b.onclick=()=>select(r.id);return b;
 }));
 if(!items.length)$('#list').textContent=rows.length?'No matching chats':'No chats yet. New test chats will appear here.';
}
function select(chat){
 if(pending||ended)return;
 $('#find').hidden=true;$('#find').value='';$('#emoji').hidden=true;
 active=chat;field.value='';form.hidden=!chat;$('#log').replaceChildren();
 room.classList.toggle('open',!!active);
 const row=rows.find(r=>r.id===chat);
 if(row)row.unread=false;
 list();render();
}
$('#search').oninput=list;$('#back').onclick=()=>select('');
form.onsubmit=async e=>{
 e.preventDefault();const text=field.value.trim();
 const row=rows.find(r=>r.id===active);
 if(!row?.key||!text||pending||ended)return;
 pending=field.disabled=true;
 const msgId=hex(random(16)), time=Date.now();
 try{
  const plain={id:msgId,t:text,from:me,to:active,ts:time};
  const body=await seal(plain,row.key),self=await seal(plain,phone);
  const history=await seal({id:msgId,time,text,device,from:me,to:row.id},device);
  await api('send','POST',{to:row.id,msgId,body,self,history});
  if(ended)return;
  if(!row.messages.some(m=>m.id===msgId))row.messages.push({id:msgId,text,time,mine:true,live:true,status:'sent'});
  field.value='';list();render(true);
 }catch{if(!ended)$('#title').textContent='Send unconfirmed. Check your phone before retrying.'}
 finally{pending=field.disabled=false;field.focus()}
};
function render(force=false){
 const current=rows.find(r=>r.id===active);
 if(!current)return;
 form.hidden=!current.key;
 $('#face').textContent=initials(current.name);
 $('#title').textContent=current.name+(current.key?'':' · Read only');
 current.messages.sort((a,b)=>a.time-b.time);
 const log=$('#log'),bottom=log.scrollHeight-log.scrollTop-log.clientHeight<70;
 const visible=current.messages.filter(m=>m.text.toLowerCase().includes($('#find').value.toLowerCase()));
 let lastDay='';
 const parts=[];
 for(const m of visible){
  const day=new Date(m.time).toLocaleDateString([],{day:'numeric',month:'short',year:'numeric'});
  if(day!==lastDay){
   const date=document.createElement('div');date.className='day';date.textContent=day;parts.push(date);lastDay=day;
  }
  const p=document.createElement('p');p.textContent=(m.sender?m.sender+String.fromCharCode(10):'')+m.text;if(m.mine)p.className='mine';
  const s=document.createElement('small');s.textContent=clock(m.time)+(m.mine?' · '+m.status:'');p.append(s);parts.push(p);
 }
 log.replaceChildren(...parts);
 if(!visible.length&&$('#find').value)log.textContent='No matching messages';
 if(bottom||force)log.scrollTop=log.scrollHeight;
}
// For the isolated online preview only, a normal phone camera can open
// the approval screen. Only a new test identity can be paired this way.
async function mobilePreview(){
 document.body.classList.add('mobilePair');
 const parts=location.hash.slice(1).split(':');
 history.replaceState(null,'','/pair');
 const [version,hash,target,deadline]=parts;
 const noLink=()=>stop('QR expired. Open a fresh code on your computer.');
 $('#code').hidden=true;$('#end').hidden=true;$('#retry').hidden=true;
 const intro=$('#link div');
 intro.replaceChildren();
 const heading=document.createElement('h1'),note=document.createElement('div'),approve=document.createElement('button');
 heading.textContent='Link a test account?';
 note.textContent='Approve only a QR you opened on your own computer. This creates a new BAATLY test account with a private chat between these two screens. Use test messages only.';
 approve.textContent='Approve login';
 intro.append(heading,note);
 $('#status').replaceChildren(approve);
 if(version!=='BAATLY3'||parts.length!==4||!/^[a-f0-9]{64}$/.test(hash)||!/^[-_a-zA-Z0-9]{43}$/.test(target)||!Number.isSafeInteger(+deadline)||+deadline<Date.now()||+deadline>Date.now()+180000)return noLink();
 let auth;
 async function mobile(path,body,method='POST'){
  const r=await fetch('/v1/'+path,{method,headers:{'Content-Type':'application/json',...(auth?{Authorization:'Bearer '+auth.token}:{})},body:JSON.stringify(body),cache:'no-store',redirect:'error',signal:AbortSignal.timeout(15000)});
  if(!r.ok)throw Error(String(r.status));
  return r.json();
 }
 approve.onclick=async()=>{
  if(+deadline<Date.now())return noLink();
  approve.disabled=true;approve.textContent='Linking…';
  try{
   identity=await pair();device=await pub(identity);
   auth=await mobile('preview/new',{});
   await mobile('keys',{x25519:device},'PUT');
   const owner=auth.user.id;
   const snapshot=await seal({me:owner,device:target,version:3},target);
   const self=await seal({web:target,owner,peer:owner,persistent:true},device);
   await mobile('web/link',{hash,device:target,self,snapshot});
   const welcome={id:hex(random(16)),text:'Connected! Send a test message between this computer and your phone.',time:Date.now(),mine:false};
   const box=await seal({id:'@phone',name:'My phone',device:target,kind:'Chat',archived:false,key:device,messages:[welcome]},target);
   await mobile('web/chats',{device:target,rows:[{peer:'@phone',box,proof:self}]});
   rows=[{id:'computer',key:target,name:'My computer',messages:[]}];
   $('#link').hidden=true;room.hidden=false;$('#end').hidden=false;
   $('header span').textContent='Test · Keep this tab open';
   select('computer');
   $('#back').hidden=true;
   $('#end').onclick=async()=>{
    try{await mobile('web/link',undefined,'DELETE');stop('Logged out')}
    catch{alert('Could not disconnect. Retry or log out on your computer.')}
   };
   form.onsubmit=async e=>{
    e.preventDefault();
    const text=field.value.trim();
    if(!text||pending||ended)return;
    pending=field.disabled=true;
    try{
     const id=hex(random(16)),time=Date.now();
     const box=await seal({id,time,text,device:target,from:'@phone',to:owner},target);
     await mobile('preview/message',{device:target,box});
     if(ended)return;
     rows[0].messages.push({id,time,text,mine:true,status:'sent'});field.value='';list();render(true);
    }catch{$('#title').textContent='Message not sent. Check connection.'}
    finally{pending=field.disabled=false;field.focus()}
   };
   while(!ended){
    try{
     const current=await mobile('web/link',undefined,'GET');
     if(current.device!==target)return stop('Logged out');
     const {events}=await mobile('inbox',undefined,'GET');
     if(ended)return;
     for(const event of events){
      if(event.type!=='previewText')continue;
      const data=await openBox(event.body,target);
      if(ended)return;
      if(data.from!==owner||data.to!=='@phone'||data.id!==event.msgId)continue;
      if(!rows[0].messages.some(m=>m.id===data.id)){
       rows[0].messages.push({id:data.id,time:data.ts,text:data.t,mine:false});list();render(true);
      }
     }
     if(events.length)await mobile('inbox/ack',{ids:events.map(e=>e.id)});
     $('header span').textContent='Test · Keep this tab open';
    }catch{$('header span').textContent='Reconnecting…'}
    await new Promise(resolve=>setTimeout(resolve,2500));
   }
  }catch(e){stop('Pairing failed. Scan a new QR in a recent Chrome or Safari browser.')}
 };
}
(${online} && location.pathname==='/pair' ? mobilePreview() : start()).catch(e=>stop(e.message==='401'?'Link ended':'Unable to connect. Check your network and browser storage, then retry.'));
</script></html>`;
  return new Response(html,{headers:{
    'Content-Type':'text/html; charset=utf-8','Cache-Control':'no-store',
    'Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff',
    'Content-Security-Policy':`default-src 'none'; script-src 'nonce-${nonce}'; style-src 'nonce-${nonce}'; font-src 'self'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'`
  }});
}
