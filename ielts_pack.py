import json
import os
import re
import time
import urllib.error
import urllib.request

# ==============================================================================
# تنظیمات اولیه (قابل اجرا با API رایگان Gemini یا Groq یا OpenRouter)
# ==============================================================================
PROVIDER = "gemini"  # گزینه‌ها: "gemini" | "groq" | "openrouter"
API_KEY = os.getenv("GEMINI_API_KEY", "YOUR_FREE_API_KEY_HERE")
SLEEP_SECONDS = 4.2  # مناسب برای ~15 RPM در پلن رایگان Gemini
INCLUDE_PERSIAN = True  # اگر ترجمه فارسی نمی‌خواهید False بگذارید

if not API_KEY or "YOUR_FREE_API_KEY" in API_KEY:
    raise SystemExit("کلید API تنظیم نشده")

PROVIDERS = {
    "gemini": {
        "url": "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions",
        "model": "gemini-2.0-flash",
    },
    "groq": {
        "url": "https://api.groq.com/openai/v1/chat/completions",
        "model": "llama-3.3-70b-versatile",
    },
    "openrouter": {
        "url": "https://openrouter.ai/api/v1/chat/completions",
        "model": "meta-llama/llama-3.3-70b-instruct:free",
    },
}

# ==============================================================================
# داده‌های قطعی محلی (بدون هزینه و بدون توهم LLM)
# ==============================================================================
AWL_WORDS = {
    "mitigate", "ambiguous", "corroborate", "fluctuate", "proliferate",
    "substantiate", "exacerbate", "prevalent", "inherent", "arbitrary",
    "coherent", "empirical", "facilitate", "hypothesis", "inevitable",
    "integral", "nuance", "paradigm", "plausible", "scrutiny",
}

CEFR_MAP = {
    "mitigate": "C1",
    "ambiguous": "B2",
    "corroborate": "C2",
    "fluctuate": "B2",
    "proliferate": "C2",
    "substantiate": "C1",
    "exacerbate": "C1",
}

JUNK_WORDS = {
    "onfang", "orped", "doughty", "peery", "bield", "betell", "bespeak",
    "balbucinate", "balbutiate", "beclothe", "becourage", "beghast",
    "consentaneous", "consentient", "contraindicate", "controvert",
    "cooccur", "descry", "doff", "educe", "enounce", "toom", "ween",
    "whelm", "withcall", "wont", "yark", "unuseful", "unexplicit",
    "worthly", "derestrict", "disconfirm", "disprefer",
}

ALLOWED_POS = {
    "noun", "verb", "adjective", "adverb", "phrasal verb",
    "phrase", "idiom", "preposition", "conjunction",
    "pronoun", "determiner", "exclamation", "other",
}

# ==============================================================================
# توابع کمکی فراخوانی API و پارس JSON با تلاش مجدد (Retry)
# ==============================================================================
def extract_json(text: str) -> dict:
    cleaned = re.sub(r"```[a-z]*\n?|```", "", text or "", flags=re.IGNORECASE).strip()
    start = cleaned.find("{")
    end = cleaned.rfind("}")
    if start == -1 or end == -1 or end < start:
        raise ValueError("JSON معتبر در پاسخ مدل یافت نشد.")
    raw_json = cleaned[start : end + 1]
    raw_json = re.sub(r",\s*([}\]])", r"\1", raw_json)
    return json.loads(raw_json)


def call_llm(prompt: str, retries: int = 3) -> dict:
    cfg = PROVIDERS[PROVIDER]
    payload = json.dumps({
        "model": cfg["model"],
        "messages": [{"role": "user", "content": prompt}],
        "temperature": 0.2,
    }).encode("utf-8")

    headers = {
        "Content-Type": "application/json",
        "Authorization": f"Bearer {API_KEY}",
    }

    last_err = None
    for attempt in range(1, retries + 1):
        try:
            req = urllib.request.Request(cfg["url"], data=payload, headers=headers, method="POST")
            with urllib.request.urlopen(req, timeout=30) as resp:
                raw = json.loads(resp.read().decode("utf-8"))
                content = raw["choices"][0]["message"]["content"]
                return extract_json(content)
        except urllib.error.HTTPError as exc:
            body = exc.read().decode("utf-8", errors="replace")[:160]
            err = RuntimeError(f"HTTP {exc.code} ({exc.reason}): {body}")
            if 400 <= exc.code < 500 and exc.code != 429:
                raise err from exc
            last_err = err
            if attempt < retries:
                time.sleep(SLEEP_SECONDS * attempt)
        except Exception as exc:
            last_err = exc
            if attempt < retries:
                time.sleep(SLEEP_SECONDS * attempt)

    raise RuntimeError(f"خطا پس از {retries} تلاش: {last_err}")


# ==============================================================================
# مرحله ۱: نرمال‌سازی ورودی و تزریق فراداده قطعی (کد پایتون)
# ==============================================================================
def stage1_normalize(word: str) -> dict:
    clean_w = re.sub(r"\s+", " ", str(word or "").strip())
    key = clean_w.lower()
    return {
        "w": clean_w,
        "key": key,
        "cefr": CEFR_MAP.get(key, "B2/C1"),
        "awl": key in AWL_WORDS,
    }


# ==============================================================================
# مراحل ۲ + ۳ (ادغام‌شده): تفکیک معناها + تعریف و مثال آیلتسی
# ==============================================================================
def stage2_3_senses_and_examples(meta: dict) -> list:
    prompt = f"""You are an IELTS lexical specialist. For the English item "{meta['w']}" (CEFR: {meta['cefr']}, AWL: {meta['awl']}), identify up to 4 core meanings useful for IELTS Reading/Writing/Speaking.
For each sense, provide its part of speech ("pos"), grammar tag ("gram"), phrasal verb separability ("sep"), a clear learner-dictionary definition ("d") in contemporary American English spelling, and one natural example sentence ("e").
Return ONLY valid JSON:
{{
  "senses": [
    {{
      "pos": "noun|verb|adjective|adverb|phrasal verb|phrase|idiom",
      "gram": "transitive|intransitive|transitive & intransitive|",
      "sep": "sep|insep|both|none|",
      "d": "...",
      "e": "..."
    }}
  ]
}}
No markdown."""
    res = call_llm(prompt)
    return res.get("senses", [])[:4]


# ==============================================================================
# مرحله ۴: هم‌آیندها (collocations)، حروف اضافه (prep) و هم‌معنی/متضاد (syn, ant)
# ==============================================================================
def stage4_lexical_relations(meta: dict, senses_de: list) -> dict:
    prompt = f"""For "{meta['w']}" and its senses {json.dumps(senses_de, ensure_ascii=False)}, provide:
1. "collocations": up to 5 natural IELTS academic/colloquial collocations containing "{meta['w']}" (or its inflected form).
2. For each sense in order, "syn" (up to 4 exact same-POS, same-register synonyms), "ant" (up to 3 exact same-POS antonyms or []), and "prep" (dependent preposition patterns like "depend on sth", "conducive to sth" or []).
Return ONLY valid JSON:
{{
  "collocations": ["..."],
  "senses_lex": [
    {{"syn": ["..."], "ant": ["..."], "prep": ["..."]}}
  ]
}}
No markdown."""
    res = call_llm(prompt)
    return {
        "collocations": res.get("collocations", [])[:5],
        "senses_lex": res.get("senses_lex", []),
    }


# ==============================================================================
# مراحل ۵ + ۶ (ادغام‌شده): خانواده کلمات (fam) + تلفظ استاندارد British IPA
# ==============================================================================
def stage5_6_family_and_ipa(meta: dict) -> dict:
    prompt = f"""For the English item "{meta['w']}", provide:
1. "ipa": standard British English IPA transcription enclosed in slashes, e.g. /.../.
2. "fam": up to 5 useful word-family members (excluding "{meta['w']}" itself) with their part of speech.
Return ONLY valid JSON:
{{
  "ipa": "/.../",
  "fam": [{{"w": "...", "pos": "noun|verb|adjective|adverb"}}]
}}
No markdown."""
    res = call_llm(prompt)
    return {
        "ipa": str(res.get("ipa", "")).strip(),
        "fam": res.get("fam", [])[:6],
    }


# ==============================================================================
# مرحله ۷: ترجمه فارسی کوتاه و طبیعی (p, ep)
# ==============================================================================
def stage7_persian(senses_de: list) -> list:
    if not INCLUDE_PERSIAN:
        return [{"p": "", "ep": ""} for _ in senses_de]
    minimal = [{"d": s.get("d", ""), "e": s.get("e", "")} for s in senses_de]
    prompt = f"""Translate the following English definitions ("d") and example sentences ("e") into concise, natural Persian ("p" and "ep") for an Iranian IELTS learner. Avoid awkward word-for-word translation.
Input: {json.dumps(minimal, ensure_ascii=False)}
Return ONLY valid JSON:
{{
  "translations": [
    {{"p": "...", "ep": "..."}}
  ]
}}
No markdown."""
    res = call_llm(prompt)
    return res.get("translations", [])


# ==============================================================================
# مرحله ۸: اعتبارسنجی و گارد نهایی قبل از ورود به اپ (کد پایتون)
# ==============================================================================
def clean_tags(items: list, limit: int = 4, forbid_word: str = "") -> list:
    out, seen = [], set()
    for x in items or []:
        for part in re.split(r"[,،]", str(x or "")):
            s = part.strip()
            k = s.lower()
            if (
                s
                and k != forbid_word.lower()
                and k not in seen
                and k not in JUNK_WORDS
            ):
                seen.add(k)
                out.append(s)
            if len(out) >= limit:
                return out
    return out


def stage8_validate(card: dict) -> dict | None:
    w = str(card.get("w", "")).strip()
    if not w or not card.get("senses"):
        return None

    ipa = str(card.get("ipa", "")).strip()
    if ipa and not (ipa.startswith("/") and ipa.endswith("/")):
        ipa = f"/{ipa.strip('/')}/"

    valid_senses = []
    for s in card["senses"]:
        d = str(s.get("d", "")).strip()
        if not d:
            continue
        pos = str(s.get("pos", "other")).lower().strip()
        if pos not in ALLOWED_POS:
            pos = "other"
        sep = str(s.get("sep", "")).strip()
        if sep not in {"sep", "insep", "both", "none"}:
            sep = ""

        valid_senses.append({
            "pos": pos,
            "gram": str(s.get("gram", "")).strip(),
            "d": d,
            "e": str(s.get("e", "")).strip(),
            "p": str(s.get("p", "")).strip(),
            "ep": str(s.get("ep", "")).strip(),
            "syn": clean_tags(s.get("syn"), 4, w),
            "ant": clean_tags(s.get("ant"), 3, w),
            "prep": clean_tags(s.get("prep"), 4),
            "sep": sep,
        })

    if not valid_senses:
        return None

    clean_fam = []
    seen_fam = {w.lower()}
    for f in card.get("fam") or []:
        fw = str(f.get("w", "")).strip()
        fpos = str(f.get("pos", "")).lower().strip()
        if fw and fw.lower() not in seen_fam and len(fw) < 40:
            seen_fam.add(fw.lower())
            clean_fam.append({"w": fw, "pos": fpos})

    return {
        "w": w,
        "ipa": ipa,
        "cefr": card.get("cefr", "B2/C1"),
        "awl": bool(card.get("awl", False)),
        "fam": clean_fam[:6],
        "collocations": clean_tags(card.get("collocations"), 5),
        "senses": valid_senses,
    }


# ==============================================================================
# اجرای پایپ‌لاین (۴ فراخوانی با ترجمه فارسی، یا ۳ فراخوانی بدون ترجمه)
# ==============================================================================
def run_pipeline_for_word(raw_word: str) -> dict | None:
    meta = stage1_normalize(raw_word)

    senses_de = stage2_3_senses_and_examples(meta)
    if not senses_de:
        return None
    time.sleep(SLEEP_SECONDS)

    lex = stage4_lexical_relations(meta, senses_de)
    time.sleep(SLEEP_SECONDS)

    fam_ipa = stage5_6_family_and_ipa(meta)
    if INCLUDE_PERSIAN:
        time.sleep(SLEEP_SECONDS)
    trs = stage7_persian(senses_de)

    final_senses = []
    for i, item in enumerate(senses_de):
        lx = lex["senses_lex"][i] if i < len(lex["senses_lex"]) else {}
        tr = trs[i] if i < len(trs) else {}
        final_senses.append({
            "pos": item.get("pos", "other"),
            "gram": item.get("gram", ""),
            "d": item.get("d", ""),
            "e": item.get("e", ""),
            "p": tr.get("p", ""),
            "ep": tr.get("ep", ""),
            "syn": lx.get("syn", []),
            "ant": lx.get("ant", []),
            "prep": lx.get("prep", []),
            "sep": item.get("sep", ""),
        })

    raw_card = {
        "w": meta["w"],
        "ipa": fam_ipa["ipa"],
        "cefr": meta["cefr"],
        "awl": meta["awl"],
        "fam": fam_ipa["fam"],
        "collocations": lex["collocations"],
        "senses": final_senses,
    }
    return stage8_validate(raw_card)


def build_pack(words: list[str], output_path: str = "ielts-pack.json"):
    existing = {}
    if os.path.exists(output_path):
        with open(output_path, "r", encoding="utf-8") as f:
            for item in json.load(f):
                existing[item["w"].lower()] = item

    for w in words:
        key = re.sub(r"\s+", " ", w.strip()).lower()
        if key in existing:
            print(f"Already exists: {w}")
            continue
        if existing:
            time.sleep(SLEEP_SECONDS)
        print(f"Processing: {w} ...")
        try:
            card = run_pipeline_for_word(w)
            if card:
                existing[key] = card
                with open(output_path, "w", encoding="utf-8") as f:
                    json.dump(list(existing.values()), f, ensure_ascii=False, indent=2)
                print(f"Saved: {w}")
            else:
                print(f"Skipped (invalid output): {w}")
        except Exception as err:
            print(f"Error on '{w}': {err}")


if __name__ == "__main__":
    sample_ielts_words = ["mitigate", "corroborate", "fluctuate", "exacerbate"]
    build_pack(sample_ielts_words, "ielts-pack.json")
