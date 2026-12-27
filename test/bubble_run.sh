mkdir -p /tmp/shots; P=app.baatly.bt; s(){ adb exec-out screencap -p > /tmp/shots/$1.png; }
adb install -r /tmp/bt/build/app/outputs/flutter-apk/app-debug.apk; adb shell appops set $P SYSTEM_ALERT_WINDOW allow; adb logcat -c; (adb logcat > /tmp/shots/log.txt &)
adb shell am start -W -n $P/.MainActivity; sleep 4; adb shell input keyevent HOME
for i in $(seq 1 40); do grep -aq "BB m1 shown" /tmp/shots/log.txt && break; sleep 1; done; sleep 1; s 0-head
W=$(adb shell wm size | grep -o "[0-9]*x[0-9]*" | tail -1); H=${W#*x}; W=${W%x*}; D=$(adb shell wm density | grep -o "[0-9]*" | tail -1)
adb shell input tap $((W-37*D/160)) $((H*28/100+42*D/160)); sleep 4; s 1-end
for n in 2 3 4 5; do adb shell input swipe $((W/2)) $((H*35/100)) $((W/2)) $((H*70/100)) 700; sleep 1; s $n-up; done
for i in $(seq 1 40); do grep -aq "BB rx" /tmp/shots/log.txt && break; sleep 1; done; sleep 2; s 6-reacted
for n in 1 2 3; do adb shell input swipe $((W/2)) $((H*35/100)) $((W/2)) $((H*60/100)) 700; sleep 1; done; s 7-after
grep -a "FATAL\|AndroidRuntime\|BB " /tmp/shots/log.txt | head -40
exit 0
