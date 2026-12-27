P=app.baatly.baatly; mkdir -p /tmp/shots
adb install -r build/app/outputs/flutter-apk/app-release.apk; adb logcat -c; (adb logcat -s flutter:V AndroidRuntime:E > /tmp/shots/log.txt &)
adb shell am start -W -n $P/.MainActivity
for i in $(seq 1 60); do sleep 5; grep -q "BENCH END\|FATAL" /tmp/shots/log.txt && break; done
adb exec-out screencap -p > /tmp/shots/1.png; grep -a "BENCH\|FATAL\|Error" /tmp/shots/log.txt | head -40; exit 0
