P=app.baatly.baatly; O=/tmp/shots; mkdir -p $O; A=build/app/outputs/flutter-apk/app-release.apk
adb install -r -g $A; adb shell cmd notification set_dnd off; adb logcat -c; (adb logcat -b main,system,events > $O/log.txt &)
adb shell am start -W -n $P/.MainActivity; adb shell input keyevent HOME
snap(){ adb exec-out screencap -p > $O/$1.png; }
till(){ for i in $(seq 1 180); do grep -qa "$1\|NS error" $O/log.txt && break; sleep 0.5; done; }
till "NS 1"; sleep 1.5; snap 1
till "NS shot-before"; adb shell cmd statusbar expand-notifications; sleep 3; snap 2
till "NS shot-after"; sleep 1; snap 3
till "NS done"
adb shell dumpsys vibrator_manager | grep -a baatly | cut -c1-300 | tail -12 > $O/vib.txt
adb shell dumpsys notification | grep -a "NotificationChannel{" | grep -a messages > $O/channels.txt
(grep -a "NS [0-9ed]\|notification_alert\|FATAL\|Bad notification\|AndroidRuntime" $O/log.txt | grep -v PROBE_ | head -60; cat $O/vib.txt) > $O/nslog.txt; rm $O/log.txt; exit 0
