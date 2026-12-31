set -e; cd test/sender; BT=$ANDROID_HOME/build-tools/$(ls $ANDROID_HOME/build-tools | sort -V | tail -1); PL=$(ls -d $ANDROID_HOME/platforms/android-3* | sort -V | tail -1)/android.jar
mkdir -p a o; cp ../../assets/wallpapers/mausam.jpg a/a.jpg
javac -source 11 -target 11 -cp $PL -d o S.java P.java; $BT/d8 --lib $PL --min-api 28 --output . $(find o -name '*.class')
$BT/aapt2 link -o u.apk -I $PL --manifest AndroidManifest.xml -A a; zip -q u.apk classes.dex; $BT/zipalign -f 4 u.apk z.apk
keytool -genkeypair -keystore k.jks -storepass android -alias a -keyalg RSA -dname CN=t 2>/dev/null; $BT/apksigner sign --ks k.jks --ks-pass pass:android --out /tmp/sender.apk z.apk; ls -l /tmp/sender.apk
