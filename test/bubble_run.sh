mkdir -p /tmp/shots; P=app.baatly.bt; s(){ adb exec-out screencap -p > /tmp/shots/$1.png; }
adb install -r /tmp/bt/build/app/outputs/flutter-apk/app-debug.apk
adb shell appops set $P SYSTEM_ALERT_WINDOW allow
adb logcat -c; adb logcat > /tmp/shots/log.txt &
adb shell settings put secure show_ime_with_hard_keyboard 1
D=$(adb shell wm density | grep -o '[0-9]*' | tail -1); W=1080; H=2280
dp(){ echo $(($1*D/160)); }
tap(){ adb shell input tap $1 $2; }
# centre of the small bubble window: "x y"
at(){ adb shell dumpsys window windows | tr -d '\r' | awk '/Window #.*BAATLY bubble/{f=1} f' | grep -oE 'rame=\[-?[0-9]+,-?[0-9]+\]\[-?[0-9]+,-?[0-9]+\]' | tr -c '0-9\n-' ' ' | awk '($3-$1)==($4-$2){print int(($1+$3)/2), int(($2+$4)/2); exit}'; }
has(){ for i in $(seq 60); do grep -aq "$1" /tmp/shots/log.txt && break; sleep 1; done; }
adb shell monkey -p $P -c android.intent.category.LAUNCHER 1; has "BB m0"
adb shell input keyevent HOME; has "BB m1"; sleep 1.5; s 1-bubble
A=$(at); echo "AT $A"; adb shell input swipe $A 200 1300 900; sleep 1.5; s 2-moved
A=$(at); echo "AT $A"; tap $A; sleep 2; s 3-open
tap 400 $((H-$(dp 48)-$(dp 45))); sleep 3; s 4-keyboard
adb shell input text "Haan%spakka"; sleep 1
# the send button: right above the keyboard
Y=$(python3 -c "print(int(1335))"); tap $((W-$(dp 32))) $Y; sleep 1.5; s 5-sent
has "BB m3"; sleep 1; s 6-second
adb shell input keyevent BACK; sleep 1; tap $(dp 109) $(dp 68); sleep 1.5; s 7-other-chat
adb shell input keyevent BACK; sleep 2; s 8-closed
A=$(at); echo "AT $A"; ( sleep 0.9; s 9-drag-to-x ) & adb shell input swipe $A $((W/2)) $((H-$(dp 102))) 2500; sleep 1.5; s 10-gone; echo "GONE [$(at)]"
grep -a "BB \|FATAL\|AndroidRuntime" /tmp/shots/log.txt | cut -c1-200 | tail -40
exit 0
