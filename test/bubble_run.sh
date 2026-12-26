mkdir -p /tmp/shots; P=app.baatly.baatly; s(){ adb exec-out screencap -p > /tmp/shots/$1.png; }
adb install -r build/app/outputs/flutter-apk/app-debug.apk; adb logcat -c; adb logcat > /tmp/shots/log.txt &
go(){ adb shell am start -n $P/.MainActivity >/dev/null; }
n=1; for d in 25 12 12; do
 adb shell am force-stop $P; go; sleep $d; adb shell input keyevent APP_SWITCH; sleep 3; s $n-cold-recents; n=$((n+1)); adb shell input keyevent HOME; sleep 1
done
adb shell am force-stop $P; go; sleep 12; adb shell input keyevent HOME; sleep 3; adb shell input keyevent APP_SWITCH; sleep 3; s 4-home-then-recents
adb shell am force-stop $P
X=/data/data/$P/shared_prefs/FlutterSharedPreferences.xml
printf '%s' '<?xml version="1.0" encoding="utf-8" standalone="yes" ?><map><string name="flutter.extras">{&quot;shd&quot;:2}</string></map>' > /tmp/p.xml
adb push /tmp/p.xml /data/local/tmp/p.xml; adb shell chmod 644 /data/local/tmp/p.xml; adb shell "run-as $P cp /data/local/tmp/p.xml $X"; adb shell "run-as $P cat $X"
go; sleep 20; adb shell input keyevent HOME; sleep 3; adb shell input keyevent APP_SWITCH; sleep 3; s 5-hide-home-recents
go; sleep 3; s 6-back
grep -a "FATAL\|E flutter" /tmp/shots/log.txt | head
exit 0
