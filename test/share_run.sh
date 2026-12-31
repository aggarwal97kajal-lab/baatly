P=app.baatly.baatly; O=/tmp/shots; L=$O/log.txt
adb install -r build/app/outputs/flutter-apk/app-release.apk; adb install -r /tmp/sender.apk; sleep 2; adb logcat -c; (adb logcat > $L &)
s(){ adb exec-out screencap -p > $O/$1.png; }
go(){ adb shell am start -f 0x10008000 -n t.sender/.S --es m "'$1'"; }
next(){ adb shell input tap 540 330; sleep 1; adb shell input tap 975 2090; sleep 4; s $1; adb shell input keyevent BACK; sleep 1; adb shell input keyevent BACK; sleep 1; }
go sunset.jpg; sleep 10; s 1-pick; next 2-photo; PID1=$(adb shell pidof $P)
go "April sheet.pdf"; sleep 4; next 3-pdf
go many; sleep 4; next 4-many
go sunset.jpg; sleep 4; adb shell input tap 540 330; sleep 1; adb shell input tap 975 2090; sleep 4; adb shell input tap 975 2090; sleep 6; s 5-sent
echo "same process: $PID1 $(adb shell pidof $P)" | tee $O/key.txt
adb shell dumpsys activity activities | grep -E "Hist .*$P" | tee -a $O/key.txt
grep -a "SI \|FATAL\|AndroidRuntime.*baatly\|has no access" $L | tee -a $O/key.txt; exit 0
