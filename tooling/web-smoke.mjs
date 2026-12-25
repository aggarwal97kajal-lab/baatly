// Exercise real Chromium storage, app routes, SQLite via local D1, and QR
// decoding. This script only targets the loopback Worker with demo auth.
import {chromium} from 'playwright-core';
import jsQR from 'jsqr';
import assert from 'node:assert/strict';
import {mkdtemp,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';

const origin='http://127.0.0.1:8787';
const profile=await mkdtemp(join(tmpdir(),'baatly-web-'));
const {subtle}=crypto;
const keyPair=()=>subtle.generateKey('X25519',false,['deriveBits']);
const b64=data=>Buffer.from(data).toString('base64url');
const pub=async pair=>b64(await subtle.exportKey('raw',pair.publicKey));
const phone=await keyPair();
const phoneKey=await pub(phone);
async function encrypt(value,device){
  const remote=await subtle.importKey('raw',Buffer.from(device,'base64url'),'X25519',false,[]);
  const eph=await keyPair();
  const e=await pub(eph);
  const shared=async pair=>Buffer.from(await subtle.deriveBits({name:'X25519',public:remote},pair.privateKey,256));
  const material=await subtle.importKey('raw',Buffer.concat([await shared(eph),await shared(phone)]),'HKDF',false,['deriveKey']);
  const salt=Buffer.concat([e,phoneKey,device].map(x=>Buffer.from(x,'base64url')));
  const key=await subtle.deriveKey({name:'HKDF',hash:'SHA-256',salt,info:Buffer.from('baatly-msg-v1')},material,{name:'AES-GCM',length:256},false,['encrypt']);
  const iv=crypto.getRandomValues(new Uint8Array(12));
  const enc=Buffer.from(await subtle.encrypt({name:'AES-GCM',iv},key,Buffer.from(JSON.stringify(value))));
  return JSON.stringify({v:1,e,n:b64(iv),c:b64(enc.subarray(0,-16)),m:b64(enc.subarray(-16))});
}

let token;
async function api(path,body,method='POST'){
  const res=await fetch(origin+'/v1/'+path,{method,headers:{'Content-Type':'application/json',...(token?{Authorization:'Bearer '+token}:{})},body:JSON.stringify(body)});
  assert.equal(res.ok,true,path+' returned '+res.status);
  return res.json();
}
const launch=()=>chromium.launchPersistentContext(profile,{channel:'chrome',headless:true});
let browser;
async function visit(){
  browser=await launch();
  const page=await browser.newPage();
  page.on('pageerror',e=>console.error(e.message));
  await page.goto(origin+'/web');
  return page;
}
try{
  assert.equal((await (await fetch(origin)).json()).otp,'demo');
  const otp=await api('auth/otp/send',{countryCode:'1',number:'2025550137'});
  assert.equal(otp.demo,true);
  const auth=await api('auth/otp/verify',{requestId:otp.requestId,code:'123456',device:'web fixture'});
  token=auth.token;
  await api('keys',{x25519:phoneKey},'PUT');
  let page=await visit();
  await page.waitForFunction(()=>document.querySelector('#status').textContent.includes('QR expires'));
  const {pixels,width}=await page.locator('#code').evaluate(c=>({pixels:Array.from(c.getContext('2d').getImageData(0,0,c.width,c.height).data),width:c.width}));
  const qr=jsQR(new Uint8ClampedArray(pixels),width,width);
  assert.ok(qr);
  const [version,hash,device]=qr.data.split(':');
  assert.equal(version,'BAATLY3');
  const snapshot=await encrypt({version:3,me:auth.user.id,device},device);
  await api('web/link',{hash,device,snapshot,self:'test-only'});
  for(let i=0;i<3;i++){
    const rows=[];
    for(let k=0;k<12;k++){
      const peer='list:'+String(i*12+k);
      const box=await encrypt({device,id:peer,kind:'Group',name:'Group '+(i*12+k),messages:[{id:'1',text:'नमस्ते',time:1,mine:false}]},device);
      rows.push({peer,box});
    }
    await api('web/chats',{device,rows});
  }
  const check=async()=>{
    await page.waitForFunction(()=>document.querySelectorAll('#list button').length===36);
    await page.locator('#search').fill('Group 35');
    await page.locator('#list button').click();
    await page.locator('#log').getByText('नमस्ते',{exact:false}).waitFor();
    assert.ok(await page.locator('form').isHidden());
  };
  await check();
  await browser.close();
  page=await visit();
  await check();
  console.log('QR pairing, 36 chats, search and restart passed');
  await api('web/link',undefined,'DELETE');
  await page.locator('#room').waitFor({state:'hidden'});
  await page.waitForFunction(()=>document.querySelector('#status').textContent==='Logged out');
  await browser.close();
  page=await visit();
  await page.waitForFunction(()=>document.querySelector('#status').textContent.includes('QR expires'));
  console.log('Remote logout and fresh QR after relaunch passed');
}finally{
  await browser?.close();
  await rm(profile,{recursive:true,force:true});
}
