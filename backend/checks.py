"""
Plain-code safety checks (no AI) shared by the generator and the web API.

  analyze(sections, sources, profile)  ->  reading grade + flags the clinician should look at
  strip_wrong_sex(sections, profile)   ->  removes bullets about the other sex (used at generation)
"""
import re

STOP = set(
    "this that with from have been were will your they them their there which would could should "
    "about after before also into more most some such than then very when where while what only "
    "other does done make made many much like just over under between through during each both "
    "even still".split()
)
NO_FACT = re.compile(r"do not mention|not covered in the provided|no details in this patient", re.I)

WEAK_BELOW = 0.5  # fewer than half of a bullet's key words appear in the passages it cites

FEMALE_ONLY = re.compile(
    r"\b(labia|labial|vulva|vagina\w*|uter(?:us|ine)|ovar\w+|cervix|cervical|pregnan\w+|menstru\w+|breasts?)\b", re.I)
MALE_ONLY = re.compile(
    r"\b(testic\w+|testes|testis|scrot\w+|penis|penile|sperm\w*|erectile|erection|impoten\w+|father\w*)\b", re.I)


def patient_sex(profile):
    p = profile.lower()
    male = re.search(r"\b(man|men|male|boy)\b", p)
    female = re.search(r"\b(woman|women|female|girl)\b", p)
    if male and not female:
        return "male"
    if female and not male:
        return "female"
    return None


def wrong_sex_terms(text, profile):
    """Words in the text that belong to the other sex than the patient (empty list if none)."""
    sex = patient_sex(profile)
    if sex == "male":
        rx = FEMALE_ONLY
    elif sex == "female":
        rx = MALE_ONLY
    else:
        return []
    return sorted({m.group(0).lower() for m in rx.finditer(text)})


def strip_wrong_sex(sections, profile):
    """Drop bullets that mention the other sex. Returns the removed bullets (for the log)."""
    removed = []
    for s in sections:
        keep = []
        for it in s["items"]:
            if wrong_sex_terms(it["text"], profile):
                removed.append({"section": s["title"], "text": it["text"]})
            else:
                keep.append(it)
        s["items"] = keep
    return removed


# ---------------------------------------------------------------- reading grade
def syllables(word):
    w = re.sub(r"[^a-z]", "", word.lower())
    if not w:
        return 0
    n = len(re.findall(r"[aeiouy]+", w))
    if w.endswith("e") and not w.endswith(("le", "ee")) and n > 1:
        n -= 1
    return max(n, 1)


def fk_grade(text):
    """Flesch-Kincaid grade level: the US school grade needed to read the text."""
    sentences = [s for s in re.split(r"[.!?]+\s+|\n+", text) if re.search(r"[A-Za-z]", s)]
    words = re.findall(r"[A-Za-z']+", text)
    if not sentences or not words:
        return None
    syl = sum(syllables(w) for w in words)
    return 0.39 * len(words) / len(sentences) + 11.8 * syl / len(words) - 15.59


def content_words(text):
    return {w for w in re.findall(r"[a-z]+", text.lower()) if len(w) >= 4 and w not in STOP}


def overlap(text, cites, src_by_id):
    cw = content_words(text)
    texts = [src_by_id[c] for c in cites if c in src_by_id]
    if not cw or not texts:
        return 0.0
    src = set()
    for t in texts:
        src |= content_words(t)
    return len(cw & src) / len(cw)


# ---------------------------------------------------------------- the report
def analyze(sections, sources, profile):
    """
    Returns {"grade": float|None, "flags": [{section, index, kind, note}], "counts": {title: n}}
    kind is "weak" (little word overlap with the cited source), "nocite", "missing" or "sex".
    """
    by_id = {s["id"]: s["text"] for s in sources}
    flags = []
    all_text = []
    for s in sections:
        is_q = s["title"].lower().startswith("questions")
        for i, it in enumerate(s["items"]):
            t = it["text"]
            all_text.append(t if t[-1:] in ".!?" else t + ".")
            terms = wrong_sex_terms(t, profile)
            if terms:
                flags.append({"section": s["title"], "index": i, "kind": "sex",
                              "note": f"Mentions {', '.join(terms)}, which does not fit this patient."})
            if is_q or NO_FACT.search(t):
                continue
            bad = [c for c in it["cites"] if c not in by_id]
            if bad:
                flags.append({"section": s["title"], "index": i, "kind": "missing",
                              "note": "Cites a source that does not exist."})
            elif not it["cites"]:
                flags.append({"section": s["title"], "index": i, "kind": "nocite",
                              "note": "No citation. Check this statement by hand."})
            elif overlap(t, it["cites"], by_id) < WEAK_BELOW:
                flags.append({"section": s["title"], "index": i, "kind": "weak",
                              "note": "Few of its key words appear in the cited source."})
    grade = fk_grade("\n".join(all_text))
    counts = {}
    for f in flags:
        counts[f["section"]] = counts.get(f["section"], 0) + 1
    return {"grade": round(grade, 1) if grade is not None else None, "flags": flags, "counts": counts}
