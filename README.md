# IELTS Vocabulary Card Generator

تولیدکننده‌ی کارت‌های واژگان آیلتس (معنا، تعریف، مثال، هم‌آیندها، خانواده‌ی کلمه، IPA و ترجمه فارسی) با زنجیره‌ی fallback بین سهمیه‌های رایگان:

**Gemini (~15 RPM) → Cloudflare Workers AI (۱۰,۰۰۰ Neuron/روز) → Pollinations (کلیدلس)**

## اجرا

```bash
export GEMINI_API_KEY=...                     # اختیاری
export CLOUDFLARE_ACCOUNT_ID=...              # اختیاری
export CLOUDFLARE_API_TOKEN=...               # اختیاری
python3 ielts_pack.py
```

- بدون هیچ کلیدی هم اجرا می‌شود (فقط Pollinations — کند، مدل ضعیف‌تر).
- وقتی سهمیه‌ی یک provider تمام شد (429/402/403)، به‌صورت خودکار به بعدی منتقل می‌شود.
- خروجی در `ielts-pack.json` ذخیره می‌شود و اجراهای بعدی کلمات تکراری را skip کرده و از ادامه می‌گیرند.

## لیست کلمات

در انتهای `ielts_pack.py`، لیست `sample_ielts_words` را با واژگان دلخواه جایگزین کنید.

## اپ اندروید (APK)

- فایل آماده‌ی نصب: [`IELTS-Flashcards.apk`](IELTS-Flashcards.apk) — نسخه‌ی debug، امضاشده
- سورس اپ (WebView): پوشه‌ی [`android/`](android/) — شامل `MainActivity.java`، رابط فارسی `index.html` و بسته‌ی ۳۰ کلمه‌ای (تولیدشده با Pollinations رایگان)
- ساخت مجدد: `android/build_apk.sh` (بعد از به‌روزرسانی `android/assets/ielts-pack.json` با خروجی اسکریپت)
- افزودن کلمه جدید در خود اپ: دکمهٔ ＋ کلمه — کلمه، معنی فارسی، تعریف و مثال را خودتان وارد کنید؛ در حافظهٔ دستگاه ذخیره می‌شود و در جست‌وجو هم میآید. حذف کلمات افزوده‌شده از درست جزئیات ممکن است.
- نصب: فایل APK را به گوشی منتقل کنید؛ برای اجرا اجازه‌ی «نصب از منابع ناشناس» لازم است.
