mkdir -p /tmp/shots; P=app.baatly.bt; s(){ adb exec-out screencap -p > /tmp/shots/$1.png; }
adb install -r /tmp/bt/build/app/outputs/flutter-apk/app-debug.apk; adb shell appops set $P SYSTEM_ALERT_WINDOW allow; adb logcat -c; (adb logcat > /tmp/shots/log.txt &)
adb shell am start -W -n $P/.MainActivity; sleep 4; adb shell input keyevent HOME
for i in $(seq 1 40); do grep -aq "BB m1 shown" /tmp/shots/log.txt && break; sleep 1; done; sleep 1; s 0-head
W=$(adb shell wm size | grep -o "[0-9]*x[0-9]*" | tail -1); H=${W#*x}; W=${W%x*}; D=$(adb shell wm density | grep -o "[0-9]*" | tail -1)
adb shell input tap $((W-37*D/160)) $((H*28/100+42*D/160)); sleep 4; s 1-end
sw(){ adb shell input swipe $((W/2)) $((H*32/100)) $((W/2)) $((H*75/100)) 500; sleep 1; }
sw; s 2-up; sw; sw; s 3-up; sw; sw; sw; s 4-top
adb shell input tap $((W*45/100)) $((H*92/100)); sleep 1; adb shell input text "Sure"; sleep 1; adb shell input tap $((W*93/100)) $((H*61/100)); sleep 2; s 5-typed; sleep 8; s 5b-delivered; sleep 9; s 5c-seen
for i in $(seq 1 40); do grep -aq "BB rx" /tmp/shots/log.txt && break; sleep 1; done; sleep 2; s 6-reacted
grep -a "FATAL\|AndroidRuntime\|BB " /tmp/shots/log.txt | head -40
exit 0
