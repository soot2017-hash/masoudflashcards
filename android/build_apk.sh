#!/bin/sh
# ساخت APK بدون Gradle — نیازمندی: JDK 17، Android build-tools 34، android.jar (platform 34)
# مسیرها را مطابق سیستم خودتان تنظیم کنید:
BT="$ANDROID_HOME/build-tools/34.0.0"
AJ="$ANDROID_HOME/platforms/android-34/android.jar"
set -e

# ۱) تعبیه‌ی آخرین نسخه‌ی بسته‌ی کلمات داخل index.html (بدون نیاز به fetch)
python3 - <<'PY'
import json, re
html = open('assets/index.html', encoding='utf-8').read()
pack = json.load(open('assets/ielts-pack.json', encoding='utf-8'))
inline = 'let EMBEDDED_PACK = ' + json.dumps(pack, ensure_ascii=False) + ';'
pat = re.compile(r'(?:let\s+)?EMBEDDED_PACK\s*=\s*\[')
m = pat.search(html)
assert m, 'EMBEDDED_PACK assignment not found in index.html'
dec = json.JSONDecoder()
obj, end = dec.raw_decode(html[m.end()-1:])
html = html[:m.start()] + inline + html[m.end()-1+end:]
if html[m.end():m.end()+1] == ';':
    html = html[:m.end()] + html[m.end()+1:]
assert len(pat.findall(html)) == 1, 'duplicate EMBEDDED_PACK assignments'
open('assets/index.html', 'w', encoding='utf-8').write(html)
print('pack embedded:', len(pack), 'cards')
PY

# ۲) کامپایل و امضا
rm -rf build && mkdir -p build/gen build/classes build/dex
"$BT/aapt2" compile --dir res -o build/res.zip
"$BT/aapt2" link -o build/base.apk -I "$AJ" --manifest AndroidManifest.xml -A assets \
  --java build/gen --min-sdk-version 21 --target-sdk-version 34 --auto-add-overlay build/res.zip
javac -source 8 -target 8 -bootclasspath "$AJ" -classpath "$AJ" -d build/classes \
  build/gen/com/masoud/flashcards/R.java src/com/masoud/flashcards/MainActivity.java 2>/dev/null
"$BT/d8" --release --lib "$AJ" --min-api 21 --output build/dex $(find build/classes -name "*.class")
cp build/base.apk build/unsigned.apk
python3 -c "import zipfile; zipfile.ZipFile('build/unsigned.apk','a',zipfile.ZIP_DEFLATED).write('build/dex/classes.dex','classes.dex')"
"$BT/zipalign" -f 4 build/unsigned.apk build/aligned.apk
[ -f debug.keystore ] || keytool -genkeypair -keystore debug.keystore -storepass android -keypass android \
  -alias androiddebugkey -keyalg RSA -keysize 2048 -validity 10000 \
  -dname "CN=Android Debug,O=Android,C=US"
"$BT/apksigner" sign --ks debug.keystore --ks-pass pass:android --out ../IELTS-Flashcards.apk build/aligned.apk
echo "built: IELTS-Flashcards.apk"
