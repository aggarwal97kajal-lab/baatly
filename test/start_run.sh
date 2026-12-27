P=app.baatly.baatly
adb install -r build/app/outputs/flutter-apk/app-release.apk; adb logcat -c; (adb logcat > /tmp/shots/log.txt &)
adb shell am start -W -n $P/.MainActivity; sleep 12; adb exec-out screencap -p > /tmp/shots/1.png
W=$(adb shell wm size | grep -o "[0-9]*x[0-9]*" | tail -1); H=${W#*x}; W=${W%x*}
adb shell input tap $((W/2)) $((H*88/100)); sleep 5; adb exec-out screencap -p > /tmp/shots/2.png
adb shell pidof $P; grep -a "FATAL\|AndroidRuntime\|flutter \|ruecaller" /tmp/shots/log.txt | head -40 > /tmp/shots/key.txt; cat /tmp/shots/key.txt; rm /tmp/shots/log.txt; exit 0
