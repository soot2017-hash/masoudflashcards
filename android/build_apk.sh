#!/bin/sh
# ساخت APK بدون Gradle — نیازمندی: JDK 17، Android build-tools 34، android.jar (platform 34)
# مسیرها را مطابق سیستم خودتان تنظیم کنید:
BT="$ANDROID_HOME/build-tools/34.0.0"
AJ="$ANDROID_HOME/platforms/android-34/android.jar"
set -e
mkdir -p build/gen build/classes build/dex
printf '<?xml version="1.0" encoding="utf-8"?>\n<resources></resources>\n' > res/values/res.xml
"$BT/aapt2" compile --dir res -o build/res.zip
"$BT/aapt2" link -o build/base.apk -I "$AJ" --manifest AndroidManifest.xml -A assets \
  --java build/gen --min-sdk-version 24 --target-sdk-version 34 --auto-add-overlay build/res.zip
javac -source 8 -target 8 -bootclasspath "$AJ" -classpath "$AJ" -d build/classes \
  build/gen/com/masoud/flashcards/R.java src/com/masoud/flashcards/MainActivity.java 2>/dev/null
"$BT/d8" --release --lib "$AJ" --min-api 24 --output build/dex $(find build/classes -name "*.class")
cp build/base.apk build/unsigned.apk
python3 -c "import zipfile; zipfile.ZipFile('build/unsigned.apk','a').write('build/dex/classes.dex','classes.dex')"
"$BT/zipalign" -f 4 build/unsigned.apk build/aligned.apk
keytool -genkeypair -keystore debug.keystore -storepass android -keypass android \
  -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 \
  -dname "CN=Android Debug,O=Android,C=US"
"$BT/apksigner" sign --ks debug.keystore --ks-pass pass:android --out IELTS-Flashcards.apk build/aligned.apk
echo "built: IELTS-Flashcards.apk"
