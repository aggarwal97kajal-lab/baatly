P=app.baatly.baatly; mkdir -p /tmp/shots; A=build/app/outputs/flutter-apk/app-release.apk
adb install -r $A; adb root; sleep 4; adb wait-for-device; adb logcat -c; (adb logcat > /tmp/shots/log.txt &)
adb shell am start -W -n $P/.MainActivity; sleep 5
D=/data/data/$P/app_flutter/media; U=$(adb shell stat -c %u /data/data/$P); adb shell mkdir -p $D; adb push $A /data/local/tmp/a.apk; adb shell cp /data/local/tmp/a.apk $D/m1.apk; adb shell chown -R $U:$U $D; adb shell restorecon -R $D
sleep 9; adb exec-out screencap -p > /tmp/shots/1.png; echo TOP $(adb shell dumpsys activity activities | grep -m2 -i "topResumed")
adb shell appops set $P REQUEST_INSTALL_PACKAGES allow; adb shell input keyevent BACK; sleep 2; adb shell am force-stop $P; adb shell am start -W -n $P/.MainActivity; sleep 9; adb exec-out screencap -p > /tmp/shots/2.png; echo TOP $(adb shell dumpsys activity activities | grep -m2 -i "topResumed")
grep -a "APKT\|REQUEST_INSTALL\|FATAL\|InstallStart" /tmp/shots/log.txt | head; rm /tmp/shots/log.txt; exit 0
