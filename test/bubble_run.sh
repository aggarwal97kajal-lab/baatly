mkdir -p /tmp/shots; P=app.baatly.baatly; s(){ adb exec-out screencap -p > /tmp/shots/$1.png; }
adb install -r build/app/outputs/flutter-apk/app-release.apk; adb logcat -c; adb logcat > /tmp/shots/log.txt &
go(){ adb shell am start -n $P/.MainActivity >/dev/null; }
go; sleep 12; s 1-open
for n in 2 3 4; do go; sleep 5; adb shell input keyevent HOME; sleep 3; adb shell input keyevent APP_SWITCH; sleep 3; s $n-home-then-recents; adb shell input keyevent HOME; sleep 2; done
adb shell am force-stop $P; go; sleep 8; adb shell input keyevent HOME; sleep 3; adb shell input keyevent APP_SWITCH; sleep 3; s 5-cold-home
grep -a "FATAL\|E flutter" /tmp/shots/log.txt | head
exit 0
