import { test, expect } from 'vitest';
import { DatabaseSync } from 'node:sqlite';
import { readFileSync } from 'node:fs';
import { webPage } from '../src/webPage';
import { browserWeb, mobileWeb } from '../src/web';
import { sha256Hex } from '../src/util';

test('browser gets a fresh CSP nonce, no third-party scripts and no cached session page',async()=>{
  const a=webPage(), b=webPage();
  const csp=a.headers.get('content-security-policy');
  expect(csp).not.toEqual(b.headers.get('content-security-policy'));
  expect(csp).toContain("frame-ancestors 'none'");
  expect(a.headers.get('cache-control')).toBe('no-store');
  expect(await a.text()).not.toMatch(/<script[^>]+src=/);
});

test('large chat list survives time passage and is removed on logout',async()=>{
  const db=new DatabaseSync(':memory:');
  db.exec("CREATE TABLE sessions(id TEXT PRIMARY KEY); INSERT INTO sessions VALUES('parent')");
  for(const name of ['9990_web_links','9991_web_chats'])
    db.exec(readFileSync('migrations/'+name+'.sql','utf8'));
  const env={DB:{
    prepare(sql:string){
      const stmt=db.prepare(sql);
      return {bind:(...args:any[])=>({
        run:()=>stmt.run(...args), first:()=>stmt.get(...args), all:()=>({results:stmt.all(...args)})
      })};
    },
    batch:(statements:any[])=>statements.map(s=>s.run())
  }};
  const token='1'.repeat(64), device='a'.repeat(43);
  const ctx=(path:string,method='GET',data?:unknown)=>{
    const url=new URL('https://example.invalid'+path);
    const req=new Request(url,{method,headers:{Authorization:'Web '+token},body:JSON.stringify(data)});
    return {req,url,env} as any;
  };
  const link='/v1/web/link',chats='/v1/web/chats';
  await mobileWeb(ctx(link,'POST',{hash:await sha256Hex(token),device,snapshot:'opaque',self:'opaque'}),'owner','parent',link);
  for(let page=0;page<5;page++){
    const rows=Array.from({length:24},(_,i)=>({peer:'user'+(24*page+i),box:'opaque'}));
    await mobileWeb(ctx(chats,'POST',{device,rows}),'owner','parent',chats);
  }
  db.exec('DELETE FROM web_links WHERE expires>0 AND expires<=9999999999999');
  for(let i=0;i<120;i+=12){
    const res=await browserWeb(ctx('/web/chats?after='+i),'/web/chats');
    expect(await res.json()).toHaveLength(12);
  }
  await browserWeb(ctx('/web/session','DELETE'),'/web/session');
  await expect(browserWeb(ctx('/web/session'),'/web/session')).rejects.toMatchObject({status:401});
  expect(db.prepare('SELECT * FROM web_chats').all()).toHaveLength(0);
  db.close();
});
