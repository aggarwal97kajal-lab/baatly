P=app.baatly.baatly; O=/tmp/shots; L=$O/log.txt
adb install -r build/app/outputs/flutter-apk/app-release.apk; sleep 2; adb logcat -c; (adb logcat > $L &)
s(){ adb exec-out screencap -p > $O/$1.png; }
adb push assets/wallpapers/mausam.jpg /sdcard/Download/sunset.jpg; echo hello > /tmp/a.txt; printf '%%PDF-1.4 x' > /tmp/b.pdf; adb push /tmp/b.pdf /sdcard/Download/April.pdf
for f in sunset.jpg April.pdf; do adb shell am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/$f; done
adb shell content call --uri content://media --method scan_volume --arg external_primary; sleep 5
adb shell content query --uri content://media/external/file --projection _id:_display_name:mime_type | tee $O/media.txt | tail -30
id(){ grep "_display_name=$1" $O/media.txt | head -1 | sed 's/.*_id=\([0-9]*\).*/\1/'; }
J=content://media/external/images/media/$(id sunset.jpg); D=content://media/external/file/$(id April.pdf)
for m in application/pdf image/jpeg video/mp4 application/vnd.android.package-archive text/plain; do for a in SEND SEND_MULTIPLE; do echo "$a $m $(adb shell cmd package query-activities --brief -a android.intent.action.$a -t $m | grep -c ShareActivity)"; done; done | tee $O/menu.txt
G="-f 0x10000001 -n $P/.ShareActivity"
echo "== cold: a photo"; adb shell am start -a android.intent.action.SEND -t image/jpeg --eu android.intent.extra.STREAM $J $G; sleep 9; s 1-pick
adb shell input tap 540 330; sleep 1; s 2-picked; adb shell input tap 975 2090; sleep 4; s 3-look
adb shell input keyevent BACK; sleep 1; adb shell input keyevent HOME; sleep 2; PID1=$(adb shell pidof $P)
echo "== warm: a PDF"; adb shell am start -a android.intent.action.SEND -t application/pdf --eu android.intent.extra.STREAM $D $G; sleep 4; adb shell input tap 540 330; sleep 1; adb shell input tap 975 2090; sleep 4; s 4-pdf; adb shell input keyevent BACK; sleep 1
echo "== text"; adb shell am start -a android.intent.action.SEND -t text/plain --es android.intent.extra.TEXT "https://example.com/goa" $G; sleep 3; adb shell input tap 540 330; sleep 1; adb shell input tap 975 2090; sleep 3; s 5-text; adb shell input keyevent BACK; sleep 1
echo "== own file"; adb shell am start -a android.intent.action.SEND -t image/jpeg --eu android.intent.extra.STREAM content://$P.fileprovider/x $G; sleep 4
echo "== broken"; adb shell am start -a android.intent.action.SEND -t image/jpeg --es android.intent.extra.STREAM nonsense $G; sleep 2
echo "same process: $PID1 $(adb shell pidof $P)" | tee $O/key.txt
adb shell dumpsys activity activities | grep -E "Hist .*$P" | tee -a $O/key.txt
grep -a "SI \|FATAL\|AndroidRuntime.*baatly" $L | tee -a $O/key.txt; exit 0
