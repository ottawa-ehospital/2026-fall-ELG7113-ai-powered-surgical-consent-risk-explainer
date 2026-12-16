"""
Evaluation of the Surgical Consent & Risk Explainer.

Three commands (run them in this order, in the My_Project folder):

  python evaluate.py run          # generates 12 drafts (about 10-12 minutes), saves eval_results.json,
                                  # then builds the two CSV files below
  python evaluate.py build [N]    # rebuilds the CSVs from eval_results.json (N = bullets to sample, default 100)
  python evaluate.py score        # reads your filled-in bullets_to_review.csv and prints the final numbers

Add  --tag v2  to any command to work on a second experiment in separate files, for example:
  python evaluate.py run --tag v2   # same 12 cases with an improved prompt; v1 files stay untouched

Files it creates:
  eval_results.json      every draft with its sources (the raw data)
  eval_cases.csv         automatic measurements per case (readability, citations, ...)
  bullets_to_review.csv  a random sample of bullets for YOU to grade by hand (open in Excel)
  eval_scores.txt        the final summary used in the report

You need your GROQ_API_KEY set for "run" (same as for the backend).
"""
import csv
import json
import random
import re
import sys
import time
from pathlib import Path
from statistics import mean

# Optional "--tag v2" keeps a second experiment in its own files (eval_results_v2.json, ...)
TAG = ""
if "--tag" in sys.argv:
    _i = sys.argv.index("--tag")
    TAG = "_" + sys.argv[_i + 1]
    del sys.argv[_i:_i + 2]

RESULTS = Path(f"eval_results{TAG}.json")
CASES_CSV = Path(f"eval_cases{TAG}.csv")
REVIEW_CSV = Path(f"bullets_to_review{TAG}.csv")
SCORES_TXT = Path(f"eval_scores{TAG}.txt")

# 4 synthetic patients per procedure, with different risk factors on purpose.
CASES = [
    ("lap_cholecystectomy", "45-year-old woman with obesity"),
    ("lap_cholecystectomy", "72-year-old man with heart disease and high blood pressure"),
    ("lap_cholecystectomy", "60-year-old woman with type 2 diabetes who takes blood thinners"),
    ("lap_cholecystectomy", "35-year-old man with no other health conditions"),
    ("robotic_prostatectomy", "68-year-old man with type 2 diabetes"),
    ("robotic_prostatectomy", "55-year-old man who smokes"),
    ("robotic_prostatectomy", "74-year-old man with heart disease and urinary problems"),
    ("robotic_prostatectomy", "62-year-old man with obesity and previous abdominal surgery"),
    ("inguinal_hernia_repair", "55-year-old man who smokes"),
    ("inguinal_hernia_repair", "40-year-old woman with no other health conditions"),
    ("inguinal_hernia_repair", "70-year-old man with lung disease"),
    ("inguinal_hernia_repair", "65-year-old man with obesity and high blood pressure"),
]

EXPECTED_SECTIONS = [
    "what the surgery is", "why it is done", "possible benefits", "possible risks",
    "warning signs after surgery", "alternatives", "what this means for this patient",
    "questions to ask your surgeon",
]

NO_FACT = re.compile(r"do not mention|not covered in the provided", re.I)

STOP = set(
    "this that with from have been were will your they them their there which would could should "
    "about after before also into more most some such than then very when where while what only "
    "other does done make made many much like just over under between through during each both "
    "even still".split()
)


# ----------------------------------------------------------------- helpers
def syllables(word):
    w = re.sub(r"[^a-z]", "", word.lower())
    if not w:
        return 0
    n = len(re.findall(r"[aeiouy]+", w))
    if w.endswith("e") and not w.endswith(("le", "ee")) and n > 1:
        n -= 1
    return max(n, 1)


def fk_grade(text):
    """Flesch-Kincaid grade level (US school grade needed to read the text)."""
    sentences = [s for s in re.split(r"[.!?]+\s+|\n+", text) if re.search(r"[A-Za-z]", s)]
    words = re.findall(r"[A-Za-z']+", text)
    if not sentences or not words:
        return None
    syl = sum(syllables(w) for w in words)
    return 0.39 * len(words) / len(sentences) + 11.8 * syl / len(words) - 15.59


def content_words(text):
    return {w for w in re.findall(r"[a-z]+", text.lower()) if len(w) >= 4 and w not in STOP}


def overlap(text, cites, src_by_id):
    """Share of the bullet's content words that appear in the passages it cites (rough proxy)."""
    cw = content_words(text)
    texts = [src_by_id[c] for c in cites if c in src_by_id]
    if not cw or not texts:
        return 0.0
    src = set()
    for t in texts:
        src |= content_words(t)
    return len(cw & src) / len(cw)


def load():
    if RESULTS.exists():
        return json.loads(RESULTS.read_text(encoding="utf-8"))
    return {}


def key(proc, prof):
    return f"{proc}|{prof}"


def ordered_results():
    data = load()
    out = []
    for i, (proc, prof) in enumerate(CASES, 1):
        r = data.get(key(proc, prof))
        if r:
            out.append((i, r))
    return out


def bullets_of(r):
    for s in r["sections"]:
        for it in s["items"]:
            yield s["title"], it


# -------------------------------------------------------------------- run
def run_all():
    import generate_explanation as ge  # imported here so build/score work without Groq

    data = load()
    for i, (proc, prof) in enumerate(CASES, 1):
        k = key(proc, prof)
        if k in data:
            print(f"[{i}/{len(CASES)}] already done, skipping: {prof}")
            continue
        print(f"[{i}/{len(CASES)}] {proc} | {prof} ...", flush=True)
        r = None
        for attempt in (1, 2):
            try:
                r = ge.run(proc, prof)
                break
            except Exception as e:  # rate limit or network: wait and retry once
                print(f"   attempt {attempt} failed: {str(e)[:150]}")
                time.sleep(65)  # Groq's limit is per minute: wait for it to reset
        if r is None:
            print("   giving up on this case (run the command again to retry it)")
            continue
        data[k] = {
            "procedure": proc,
            "profile": prof,
            "model": r["model"],
            "finish_reason": r["finish_reason"],
            "answer_text": r["answer_text"],
            "sections": r["sections"],
            "sources": r["sources"],
            "profile_check": r["profile_check"],
        }
        RESULTS.write_text(json.dumps(data, indent=1), encoding="utf-8")
        print("   done; waiting 45 seconds (Groq per-minute limit)")
        time.sleep(45)
    build()


# ------------------------------------------------------------------ build
def case_metrics(case_id, r):
    items = list(bullets_of(r))
    ids = {s["id"] for s in r["sources"]}
    factual = [(t, it) for t, it in items if not t.lower().startswith("questions")
               and not NO_FACT.search(it["text"])]
    with_cite = [it for _, it in factual if it["cites"]]
    missing = sum(1 for _, it in items for c in it["cites"] if c not in ids)
    titles = {s["title"].strip().lower() for s in r["sections"]}
    answer = "\n".join(
        it["text"] if it["text"][-1:] in ".!?" else it["text"] + "." for _, it in items
    )
    src_text = "\n".join(s["text"] for s in r["sources"])
    fk_a, fk_s = fk_grade(answer), fk_grade(src_text)
    return {
        "case_id": case_id,
        "procedure": r["procedure"],
        "profile": r["profile"],
        "finish_reason": r["finish_reason"],
        "sections_found": sum(1 for t in EXPECTED_SECTIONS if t in titles),
        "bullets": len(items),
        "factual_bullets": len(factual),
        "pct_factual_with_citation": round(100 * len(with_cite) / len(factual), 1) if factual else 0,
        "citations_to_missing_source": missing,
        "fk_grade_explanation": round(fk_a, 1) if fk_a is not None else "",
        "fk_grade_sources": round(fk_s, 1) if fk_s is not None else "",
    }


def build(sample_n=100):
    results = ordered_results()
    if not results:
        print("No results yet. Run: python evaluate.py run")
        return
    rows = [case_metrics(i, r) for i, r in results]
    with open(CASES_CSV, "w", newline="", encoding="utf-8-sig") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        w.writeheader()
        w.writerows(rows)

    # Candidate bullets for hand grading: factual statements only
    cands = []
    for i, r in results:
        src_by_id = {s["id"]: s["text"] for s in r["sources"]}
        for title, it in bullets_of(r):
            if title.lower().startswith("questions") or NO_FACT.search(it["text"]):
                continue
            cited_text = "\n\n".join(
                f"[{c}] {src_by_id[c]}" for c in it["cites"] if c in src_by_id
            )
            cands.append({
                "case_id": i,
                "procedure": r["procedure"],
                "profile": r["profile"],
                "section": title,
                "bullet": it["text"],
                "cited_sources": " ".join(f"[{c}]" for c in it["cites"]),
                "word_overlap": round(overlap(it["text"], it["cites"], src_by_id), 2),
                "cited_text": cited_text or "(NO CITATION)",
                "ai_pregrade": "",
                "ai_note": "",
                "supported_2_1_0": "",
                "wrong_number_1": "",
                "notes": "",
            })
    rng = random.Random(42)  # fixed seed: same sample every time
    sample = rng.sample(cands, min(sample_n, len(cands)))
    sample.sort(key=lambda c: c["case_id"])
    target = REVIEW_CSV
    if REVIEW_CSV.exists():
        old_rows = read_review()
        if any((r.get("supported_2_1_0") or r.get("ai_pregrade") or "").strip() for r in old_rows):
            target = Path("bullets_to_review_NEW.csv")  # protect existing grades
            print(f"\n{REVIEW_CSV} already contains grades, so it was NOT overwritten.")
    with open(target, "w", newline="", encoding="utf-8-sig") as f:
        w = csv.DictWriter(f, fieldnames=list(sample[0].keys()))
        w.writeheader()
        w.writerows(sample)

    print(f"\nWrote {CASES_CSV} ({len(rows)} cases) and {target} ({len(sample)} bullets to grade).")
    print_auto(rows)


def print_auto(rows, out=None):
    def p(s=""):
        print(s)
        if out is not None:
            out.append(s)

    fa = [r["fk_grade_explanation"] for r in rows if r["fk_grade_explanation"] != ""]
    fs = [r["fk_grade_sources"] for r in rows if r["fk_grade_sources"] != ""]
    p("AUTOMATIC MEASUREMENTS (all cases)")
    p(f"  Cases generated:                 {len(rows)}")
    p(f"  Cases with all 8 sections:       {sum(1 for r in rows if r['sections_found'] == 8)}")
    p(f"  Total bullets:                   {sum(r['bullets'] for r in rows)}")
    p(f"  Factual bullets with a citation: {mean(r['pct_factual_with_citation'] for r in rows):.1f}% (average)")
    p(f"  Citations to a missing source:   {sum(r['citations_to_missing_source'] for r in rows)}")
    if fa:
        p(f"  Reading grade, AI explanation:   {mean(fa):.1f} (Flesch-Kincaid, average)")
    if fs:
        p(f"  Reading grade, source passages:  {mean(fs):.1f} (Flesch-Kincaid, average)")


# ------------------------------------------------------------------ score
def read_review():
    raw = REVIEW_CSV.read_bytes()
    for enc in ("utf-8-sig", "cp1252"):
        try:
            text = raw.decode(enc)
            break
        except UnicodeDecodeError:
            continue
    import io
    return list(csv.DictReader(io.StringIO(text)))


def pct(n, d):
    return f"{100 * n / d:.1f}%" if d else "n/a"


def score():
    if not REVIEW_CSV.exists():
        print("bullets_to_review.csv not found. Run: python evaluate.py build")
        return
    rows = read_review()
    graded = [r for r in rows if (r.get("supported_2_1_0") or "").strip() in ("0", "1", "2")]
    out = []

    def p(s=""):
        print(s)
        out.append(s)

    ai = [r for r in rows if (r.get("ai_pregrade") or "").strip() in ("0", "1", "2")]
    if ai:
        n = len(ai)
        a2 = sum(1 for r in ai if r["ai_pregrade"].strip() == "2")
        a1 = sum(1 for r in ai if r["ai_pregrade"].strip() == "1")
        a0 = sum(1 for r in ai if r["ai_pregrade"].strip() == "0")
        p(f"AI PRE-GRADE ({n} bullets; graded by Claude, to be validated by the human grades below)")
        p(f"  Fully supported: {a2} ({pct(a2, n)})   Partly: {a1} ({pct(a1, n)})   Not supported: {a0} ({pct(a0, n)})")
        p()
        labels = ("0", "1", "2")
        both = [r for r in graded if (r.get("ai_pregrade") or "").strip() in labels]
        if both:
            agree = sum(1 for r in both if r["ai_pregrade"].strip() == r["supported_2_1_0"].strip())
            p(f"AGREEMENT: human and AI grades match on {agree} of {len(both)} bullets ({pct(agree, len(both))})")
            po = agree / len(both)
            pe = sum(
                (sum(1 for r in both if r["ai_pregrade"].strip() == l) / len(both))
                * (sum(1 for r in both if r["supported_2_1_0"].strip() == l) / len(both))
                for l in labels
            )
            if pe < 1:
                p(f"  Cohen's kappa: {(po - pe) / (1 - pe):.2f}  (0.6-0.8 = good, above 0.8 = very good)")
            p("  Disagreements to look at (row number in the CSV file, AI grade vs your grade):")
            for idx, r in enumerate(rows, 2):
                a, h = (r.get("ai_pregrade") or "").strip(), (r.get("supported_2_1_0") or "").strip()
                if h in labels and a in labels and a != h:
                    p(f"    row {idx}: AI {a}, you {h}  | {r['bullet'][:70]}")
            p()

    p(f"HAND-GRADED SUPPORT ({len(graded)} of {len(rows)} sampled bullets graded)")
    if not graded:
        p("  Nothing graded yet. Fill the 'supported_2_1_0' column with 2, 1 or 0.")
    else:
        n = len(graded)
        c2 = sum(1 for r in graded if r["supported_2_1_0"].strip() == "2")
        c1 = sum(1 for r in graded if r["supported_2_1_0"].strip() == "1")
        c0 = sum(1 for r in graded if r["supported_2_1_0"].strip() == "0")
        wrong = sum(1 for r in graded if (r.get("wrong_number_1") or "").strip() == "1")
        p(f"  Fully supported by the cited passage: {c2}  ({pct(c2, n)})")
        p(f"  Partly supported / overstated:        {c1}  ({pct(c1, n)})")
        p(f"  Not supported by the cited passage:   {c0}  ({pct(c0, n)})")
        p(f"  Supported at least partly:            {c2 + c1}  ({pct(c2 + c1, n)})")
        p(f"  Wrong citation number (fact is in another listed source): {wrong}  ({pct(wrong, n)})")

        def breakdown(field, label):
            p(f"\n  By {label}:")
            groups = {}
            for r in graded:
                groups.setdefault(r[field], []).append(r)
            for g, rs in sorted(groups.items()):
                full = sum(1 for r in rs if r["supported_2_1_0"].strip() == "2")
                p(f"    {g[:45]:45s} n={len(rs):3d}  fully supported {pct(full, len(rs))}")

        breakdown("procedure", "procedure")
        breakdown("section", "section")

        # does the cheap word-overlap check agree with the human grades?
        lo = [r for r in graded if float(r["word_overlap"] or 0) < 0.5]
        if lo:
            bad = sum(1 for r in lo if r["supported_2_1_0"].strip() != "2")
            p(f"\n  Bullets with word overlap < 0.5: {len(lo)}; {bad} of them not fully supported ({pct(bad, len(lo))})")

    p()
    results = ordered_results()
    if results:
        print_auto([case_metrics(i, r) for i, r in results], out)
    SCORES_TXT.write_text("\n".join(out), encoding="utf-8")
    print(f"\nSaved to {SCORES_TXT}")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "run":
        run_all()
    elif cmd == "build":
        build(int(sys.argv[2]) if len(sys.argv) > 2 else 100)
    elif cmd == "score":
        score()
    else:
        print(__doc__)
