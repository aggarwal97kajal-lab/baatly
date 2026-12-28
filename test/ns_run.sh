P=app.baatly.baatly; O=/tmp/shots; mkdir -p $O; A=build/app/outputs/flutter-apk/app-release.apk
adb install -r -g $A; adb logcat -c; (adb logcat > $O/log.txt &)
adb shell am start -W -n $P/.MainActivity; adb shell input keyevent HOME
snap(){ adb exec-out screencap -p > $O/$1.png; }
for i in $(seq 1 60); do grep -qa "NS 1" $O/log.txt && break; sleep 0.5; done
sleep 0.7; snap 1a; sleep 0.4; snap 1b; sleep 0.4; snap 1c
for i in $(seq 1 60); do grep -qa "NS done\|NS error" $O/log.txt && break; sleep 0.5; done
sleep 2; adb shell cmd statusbar expand-notifications; sleep 2; snap 2a; sleep 0.35; snap 2b
adb shell input swipe 540 500 540 1100 400; sleep 2; snap 3
adb shell cmd uimode night yes; sleep 2; snap 4
adb shell dumpsys notification --noredact | grep -aE "NotificationRecord|channel=|actions=|\[[0-9]\] \"|contentView|bigContentView|seen=|mSound|mVibration|tickerText" | grep -a -B1 -A8 "$P" | head -80 > $O/dump.txt
adb shell dumpsys notification | grep -a "NotificationChannel{" | grep -a messages > $O/channels.txt
grep -a "NS \|FATAL\|RemoteViews\|Bad notification\|AndroidRuntime" $O/log.txt | head -40 > $O/nslog.txt; rm $O/log.txt; exit 0
