// Loads only the bundled local Worker and the current machine's local D1.
// USB direction is phone loopback -> PC loopback. No inbound LAN listener.
import { spawn, execFileSync } from 'node:child_process';
import { existsSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { setTimeout as sleep } from 'node:timers/promises';
const cwd = fileURLToPath(new URL('../server/', import.meta.url));
process.chdir(cwd);
if (Number(process.versions.node.split('.')[0]) < 22) throw Error('Install Node.js 24 LTS.');
if (existsSync('.dev.vars') || existsSync('.env')) throw Error('Use a clean branch download without development secrets.');
const run = (cmd,args)=>execFileSync(cmd,args,{stdio:'inherit'});
const base='http://127.0.0.1:8787';
if(await fetch(base,{signal:AbortSignal.timeout(1500)}).catch(()=>null)) throw Error('Port 8787 already in use. Stop the existing server first.');
const windows=process.platform==='win32';
const adb=process.env.ANDROID_HOME ? process.env.ANDROID_HOME+'/platform-tools/adb'+(windows?'.exe':'') : 'adb';
const devices=execFileSync(adb,['devices'],{encoding:'utf8'}).split(/\r?\n/).filter(line=>/\sdevice$/.test(line)).map(line=>line.split(/\s/)[0]);
if(devices.length!==1)throw Error('Connect one test phone via USB and approve USB debugging on your own PC.');
const reverse=(...args)=>run(adb,['-s',devices[0],'reverse',...args]);
if(!existsSync('node_modules/wrangler/bin/wrangler.js')){
  if(windows)run('cmd.exe',['/d','/c','npm ci']);
  else run('npm',['ci']);
}
const cli='node_modules/wrangler/bin/wrangler.js';
run(process.execPath,[cli,'d1','migrations','apply','baatly-db','--local']);
const worker=spawn(process.execPath,[cli,'dev','--local','--ip','127.0.0.1','--port','8787'],{stdio:'inherit'});
let forwarded=false;
function cleanup(){
  if(forwarded){
    forwarded=false;
    try{ reverse('--remove','tcp:8787'); }catch{}
  }
  if(worker.exitCode===null)worker.kill();
}
process.once('SIGINT',()=>{cleanup();process.exit(0)});
process.once('SIGTERM',()=>{cleanup();process.exit(0)});
try{
  let ready=false;
  for(let i=0;i<60;i++){
    const res=await fetch(base,{signal:AbortSignal.timeout(1000)}).catch(()=>null);
    if(res?.ok){
      const data=await res.json();
      if(data.name!=='baatly-api'||data.otp!=='demo')throw Error('Expected isolated test server in demo mode.');
      ready=true;
      break;
    }
    if(worker.exitCode!==null)break;
    await sleep(1000);
  }
  if(!ready)throw Error('Local Worker did not start.');
  reverse('--no-rebind','tcp:8787','tcp:8787');
  forwarded=true;
  console.log('BAATLY Test is ready. Use a fictional test number and demo OTP 123456. Keep USB connected.');
  console.log(base+'/web');
  if(windows)run('cmd.exe',['/d','/c','start','','http://127.0.0.1:8787/web']);
  await new Promise(resolve=>worker.once('exit',resolve));
}finally{cleanup()}
