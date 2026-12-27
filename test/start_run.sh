P=app.baatly.baatly
adb install -r build/app/outputs/flutter-apk/app-release.apk; adb root; sleep 4; adb wait-for-device; adb logcat -c; (adb logcat > /tmp/shots/log.txt &)
for x in RECORD_AUDIO CAMERA POST_NOTIFICATIONS; do adb shell pm grant $P android.permission.$x; done
adb shell am start -W -n $P/.MainActivity; sleep 12; adb exec-out screencap -p > /tmp/shots/1.png
adb shell am start-foreground-service -n $P/.CallService --es title Shivani --es text "'Ongoing video call'" --ez video true; sleep 3
adb shell input keyevent HOME; sleep 5
adb shell dumpsys activity services $P | grep -i "CallService\|foreground\|types" > /tmp/shots/service.txt; cat /tmp/shots/service.txt
adb shell cmd statusbar expand-notifications; sleep 3; adb exec-out screencap -p > /tmp/shots/2.png
adb shell pidof $P; grep -a "FATAL\|AndroidRuntime\|ForegroundService" /tmp/shots/log.txt | head -40 > /tmp/shots/key.txt; cat /tmp/shots/key.txt; rm /tmp/shots/log.txt; exit 0
