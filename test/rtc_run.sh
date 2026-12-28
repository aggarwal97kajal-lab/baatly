P=app.baatly.baatly; O=/tmp/shots; mkdir -p $O
adb install -r -g build/app/outputs/flutter-apk/app-release.apk; adb shell mkdir -p /sdcard/Documents/Work/Deep; adb shell "echo hello > /sdcard/Documents/Work/Deep/BalanceSheet_2026.csv; echo x > /sdcard/Documents/Work/photo.webp; echo y > /sdcard/Documents/Work/Rent.docx"
adb logcat -c; (adb logcat -b main,system,crash > $O/log.txt &)
adb shell am start -W -n $P/.MainActivity
till(){ for i in $(seq 1 120); do grep -qa "$1\|NS error\|NS done" $O/log.txt && break; sleep 0.5; done; }
tap(){ adb shell uiautomator dump /sdcard/u.xml >/dev/null; adb pull /sdcard/u.xml /tmp/u.xml >/dev/null; B=$(python3 - "$1" <<'P'
import re,sys
s=open('/tmp/u.xml').read()
for m in re.finditer(r'<node [^>]*>',s):
    n=m[0]
    if re.search(r'(text|content-desc)="'+sys.argv[1]+'"',n,re.I):
        b=list(map(int,re.findall(r'\d+',re.search(r'bounds="([^"]+)"',n)[1]))); print((b[0]+b[2])//2,(b[1]+b[3])//2); break
P
); echo "tap $1 -> $B" >> $O/taps.txt; [ -n "$B" ] && adb shell input tap $B; sleep 2; adb exec-out screencap -p > $O/p$(date +%s).png; }
till "NS pick"; sleep 3; adb exec-out screencap -p > $O/p0.png
tap "Documents"; tap "Work"; tap "Use this folder"; tap "Allow"
till "NS done"
(grep -a "NS \|FATAL\|AndroidRuntime" $O/log.txt | cut -c1-400 | head -60; cat $O/taps.txt) > $O/nslog.txt; rm $O/log.txt; exit 0
