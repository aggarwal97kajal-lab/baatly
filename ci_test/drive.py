import re,subprocess,threading,time,sys,os
PKG='app.baatly.baatly'
def adb(*a,t=40):
    try: return subprocess.run(['adb',*a],capture_output=True,timeout=t).stdout
    except Exception as e: print('adb',a,e); return b''
def ui():
    adb('shell','uiautomator','dump','/sdcard/u.xml'); return adb('shell','cat','/sdcard/u.xml').decode(errors='ignore')
def tap(names,secs=30):
    end=time.time()+secs
    while time.time()<end:
        x=ui()
        for n in names:
            m=re.search(r'text="%s"[^>]*?bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"'%re.escape(n),x,re.I)
            if m:
                a=list(map(int,m.groups())); adb('shell','input','tap',str((a[0]+a[2])//2),str((a[1]+a[3])//2)); print('tapped',n,re.findall(r'text="([^"]+)"',x)[:12],flush=True); return True
        time.sleep(1)
    print('not found',names,re.findall(r'text="([^"]+)"',x)[:40],flush=True); return False
def grant():
    x=''
    if tap(['Start now','Share screen','Start','Next','Share'],25):
        time.sleep(1.5)
def shot(n):
    threading.Thread(target=small,args=(n,)).start()
def small(n):
    from PIL import Image; import io,base64
    im=Image.open(io.BytesIO(adb('exec-out','screencap','-p'))).convert('RGB').resize((324,720)); b=io.BytesIO(); im.save(b,'JPEG',quality=60)
    print('IMG',n,base64.b64encode(b.getvalue()).decode(),flush=True)
def shot_old(n):
    open(f'shots/{n}.png','wb').write(adb('exec-out','screencap','-p'))
os.makedirs('shots',exist_ok=True)
adb('install','-r','build/app/outputs/flutter-apk/app-debug.apk',t=200)
adb('shell','pm','grant',PKG,'android.permission.POST_NOTIFICATIONS')
adb('logcat','-c')
p=subprocess.Popen(['adb','logcat','-v','brief'],stdout=subprocess.PIPE,text=True,errors='ignore')
f=open('shots/logcat.txt','w')
adb('shell','am','start','-n',PKG+'/.MainActivity')
threading.Timer(330,p.kill).start()
def act(l):
    if ' ask' in l: grant(); shot('after_'+l.split('STEST ')[1].strip().replace(' ','_'))
    elif 'SHOT' in l: time.sleep(3); shot(l.split('SHOT ')[1].strip())
    elif 'SLEEP' in l: adb('shell','input','keyevent','KEYCODE_SLEEP')
    elif 'WAKE' in l: adb('shell','input','keyevent','KEYCODE_WAKEUP'); time.sleep(1); adb('shell','wm','dismiss-keyguard')
    elif 'NOTIF' in l:
        time.sleep(2); adb('shell','cmd','statusbar','expand-notifications'); time.sleep(2); shot('notif'); adb('shell','input','swipe','540','1200','540','500'); time.sleep(1); shot('notif2'); open('shots/ui.xml','w').write(ui()); tap(['Stop sharing'],25); time.sleep(1); shot('after_notif'); adb('shell','cmd','statusbar','collapse')
for l in p.stdout:
    f.write(l)
    if 'STEST' in l or 'FATAL' in l or 'AndroidRuntime' in l: print(l.strip(),flush=True)
    if 'STEST' in l:
        threading.Thread(target=act,args=(l,)).start()
        if 'DONE' in l: time.sleep(4); break
f.close(); p.kill(); os._exit(0)
