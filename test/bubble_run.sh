mkdir -p /tmp/shots; P=app.baatly.baatly; s(){ adb exec-out screencap -p > /tmp/shots/$1.png; }
adb install -r build/app/outputs/flutter-apk/app-debug.apk; adb logcat -c; adb logcat > /tmp/shots/log.txt &
go(){ adb shell am start -n $P/.MainActivity >/dev/null; }
go; sleep 25; s 1-open
adb shell input keyevent APP_SWITCH; sleep 3; s 2-blur
go; sleep 3; s 3-back
adb shell input swipe 540 2275 540 1500 400; sleep 2; s 4-home
adb shell input keyevent APP_SWITCH; sleep 3; s 5-blur-after-swipe
adb shell am force-stop $P
X=/data/data/$P/shared_prefs/FlutterSharedPreferences.xml
adb shell "run-as $P cat $X" | head -c 1500
adb shell "run-as $P sh -c 'echo \"<?xml version=\\\"1.0\\\" encoding=\\\"utf-8\\\"?><map><string name=\\\"flutter.extras\\\">{&quot;shd&quot;:2}</string></map>\" > $X'"
adb shell "run-as $P cat $X"
go; sleep 20; s 6-open-hide
adb shell input keyevent APP_SWITCH; sleep 3; s 7-hidden
grep -a "FATAL\|E/flutter\|E flutter" /tmp/shots/log.txt | head
exit 0
