set -x
mkdir -p /tmp/shots; P=app.baatly.bt; s(){ adb exec-out screencap -p > /tmp/shots/$1.png; }
adb install -r /tmp/bt/build/app/outputs/flutter-apk/app-debug.apk
adb shell appops set $P SYSTEM_ALERT_WINDOW allow
adb logcat -c; adb logcat > /tmp/shots/log.txt &
adb shell settings put secure show_ime_with_hard_keyboard 1
W=1080; H=2280
adb shell monkey -p $P -c android.intent.category.LAUNCHER 1
for i in $(seq 60); do grep -q "BB m0" /tmp/shots/log.txt && break; sleep 1; done
adb shell input keyevent HOME
for i in $(seq 40); do grep -q "BB m1" /tmp/shots/log.txt && break; sleep 1; done
sleep 1.5; s 1-bubble
D=$(adb shell wm density | grep -o '[0-9]*' | tail -1); K=$((D/160)); adb shell wm size
tap(){ adb shell input tap $1 $2; }
X=$((W-37*D/160)); Y=$((H*28/100+42*D/160))
adb shell input swipe $X $Y 200 1300 500; sleep 1; s 2-moved
tap $((37*D/160)) $((1300)); sleep 2; s 3-open
tap 400 $((H-60*D/160-60)); sleep 3; s 4-keyboard
adb shell input text "Haan%spakka"; sleep 1; s 5-typed
adb shell dumpsys window windows | grep -A12 "BAATLY bubble" | head -40 > /tmp/shots/win.txt
tap $((W-38*D/160)) $(python3 /dev/stdin <<PY
print(int(0.5*$H))
PY
); sleep 1
for i in $(seq 40); do grep -q "BB m3" /tmp/shots/log.txt && break; sleep 1; done
sleep 1; s 6-second
adb shell input keyevent BACK; sleep 1; s 7-back1
adb shell input keyevent BACK; sleep 2; s 8-back2
grep "BB \|FATAL\|AndroidRuntime" /tmp/shots/log.txt | tail -40
exit 0
