import {chromium} from 'playwright-core';
import jsQR from 'jsqr';
import assert from 'node:assert/strict';
const origin='https://baatly-web-test.pitaragames.workers.dev';
const browser=await chromium.launch({channel:'chrome',headless:true});
try{
 const desktop=await browser.newPage();
 const mobile=await browser.newPage({viewport:{width:390,height:800},isMobile:true,hasTouch:true});
 for(const page of [desktop,mobile]){
   page.on('pageerror',e=>console.error(e.name,e.message.slice(0,120)));
   page.on('response',r=>{if(r.status()>=400&&r.status()!==401)console.log(r.status(),new URL(r.url()).pathname)});
 }
 await desktop.goto(origin+'/web');
 assert.equal(await desktop.locator('header strong').evaluate(e=>getComputedStyle(e).color),'rgb(200, 85, 61)');
 assert.equal(await desktop.locator('body').evaluate(e=>getComputedStyle(e).backgroundColor),'rgb(251, 246, 239)');
 await desktop.locator('#help').click();
 await desktop.locator('#guide button').click();
 await desktop.setViewportSize({width:1440,height:760});
 await desktop.waitForFunction(()=>document.querySelector('#status').textContent.includes('QR expires'));
 await desktop.screenshot({path:'/tmp/login.png'});
 await desktop.waitForFunction(()=>document.querySelector('#status').textContent.includes('QR expires'));
 const {pixels,width}=await desktop.locator('#code').evaluate(c=>({pixels:Array.from(c.getContext('2d').getImageData(0,0,c.width,c.height).data),width:c.width}));
 const code=jsQR(new Uint8ClampedArray(pixels),width,width);
 assert.ok(code?.data.startsWith(origin+'/pair#BAATLY3:'));
 await mobile.goto(code.data);
 await mobile.screenshot({path:'/tmp/mobile.png'});
 assert.equal(await mobile.getByRole('button',{name:'Approve login'}).evaluate(e=>getComputedStyle(e).backgroundColor),'rgb(200, 85, 61)');
 await mobile.getByRole('button',{name:'Approve login'}).click();
 await mobile.locator('form input').waitFor();
 await desktop.locator('#list button').first().click();
 console.log('Live QR, phone approval and session connected');
 async function send(sender,receiver,body){
   await sender.locator('form input').fill(body);
   await sender.locator('#send').click();
   await receiver.locator('#log').getByText(body,{exact:false}).waitFor();
 }
 await send(desktop,mobile,'Desktop test 1');
 await send(mobile,desktop,'फ़ोन से जवाब');
 assert.equal(await desktop.locator('#log .mine').first().evaluate(e=>getComputedStyle(e).backgroundColor),'rgb(200, 85, 61)');
 await desktop.locator('#findButton').click();
 await desktop.locator('#find').fill('Desktop');
 assert.equal(await desktop.locator('#log p').count(),1);
 await desktop.locator('#findButton').click();
 await desktop.locator('#smile').click();
 await desktop.locator('#emoji button').first().click();
 assert.ok(await desktop.locator('form input').inputValue());
 await desktop.locator('form input').fill('');
 assert.ok(await desktop.evaluate(async()=> (await document.fonts.load('16px BaatlyDevanagari','हिंदी')).length>0));
 await desktop.evaluate(async()=>{
   await document.fonts.ready;
   await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
 });
 const cdp=await desktop.context().newCDPSession(desktop);
 await cdp.send('DOM.enable');
 await cdp.send('CSS.enable');
 const {root}=await cdp.send('DOM.getDocument');
 const {nodeId}=await cdp.send('DOM.querySelector',{nodeId:root.nodeId,selector:'#log'});
 const fonts=await cdp.send('CSS.getPlatformFontsForNode',{nodeId});
 console.log('Chat fonts',fonts.fonts.map(f=>f.familyName));
 await desktop.screenshot({path:'/tmp/chat.png'});
 console.log('Both directions delivered');
 await desktop.reload();
 await desktop.locator('#list button').first().click();
 await desktop.locator('#log').getByText('Desktop test 1',{exact:false}).waitFor();
 await desktop.locator('#log').getByText('फ़ोन से जवाब',{exact:false}).waitFor();
 await mobile.locator('#end').click();
 await desktop.waitForFunction(()=>document.querySelector('#status').textContent==='Logged out');
 console.log('Online history, reload and logout confirmed');
}finally{await browser.close()}
