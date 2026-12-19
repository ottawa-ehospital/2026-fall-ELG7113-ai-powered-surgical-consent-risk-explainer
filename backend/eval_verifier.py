"""
How good is the AI verifier? Compare it with YOUR hand grades.

  python eval_verifier.py bullets_to_review_v3.csv            # uses rows you graded (supported_2_1_0)
  python eval_verifier.py bullets_to_review_v3.csv --ai       # no hand grades yet: use ai_pregrade (weaker evidence)

The number that matters is the FALSE RELEASE rate: bullets you graded 0 or 1 (not fully supported)
that the verifier called "supported", because those would reach a patient without a clinician.
Needs GROQ_API_KEY. About 2 seconds per bullet (free-tier rate limits may slow it down).
"""
import csv
import re
import sys
import time

import verifier


def rows(path, use_ai):
    col = "ai_pregrade" if use_ai else "supported_2_1_0"
    out = []
    for r in csv.DictReader(open(path, encoding="utf-8-sig")):
        g = (r.get(col) or "").strip()
        if g in ("0", "1", "2"):
            out.append((r, int(g)))
    return out


def sources_from(cited_text):
    parts = re.split(r"\[(\d+)\]\s", cited_text)
    return [{"id": int(parts[i]), "source": "", "text": parts[i + 1].strip()}
            for i in range(1, len(parts) - 1, 2)]


def main():
    if len(sys.argv) < 2:
        return print(__doc__)
    use_ai = "--ai" in sys.argv
    data = rows(sys.argv[1], use_ai)
    if not data:
        return print("No graded rows found. Fill in supported_2_1_0 (or use --ai).")
    if use_ai:
        print("NOTE: using AI pre-grades as the reference. Hand grades are better evidence.\n")
    tp = fp = fn = tn = failed = 0
    misses = []
    for k, (r, g) in enumerate(data, 1):
        cites = [int(c) for c in re.findall(r"\d+", r["cited_sources"])]
        sections = [{"title": r["section"], "items": [{"text": r["bullet"], "cites": cites}]}]
        v = verifier.verify(sections, sources_from(r["cited_text"]))
        if not v["ok"]:
            failed += 1
            print(f"  row {k}: verifier failed ({v['error']})")
            continue
        verdict = next(iter(v["verdicts"].values()), {"verdict": "supported"})["verdict"]
        released = verdict == "supported"
        good = g == 2
        if released and good: tp += 1
        elif released and not good:
            fp += 1
            misses.append((r["case_id"], r["bullet"], g))
        elif not released and good: fn += 1
        else: tn += 1
        time.sleep(2)
    n = tp + fp + fn + tn
    print(f"\nGraded rows judged: {n} (verifier failed on {failed})")
    print(f"  released and fully supported : {tp}")
    print(f"  released but NOT fully supported (false release): {fp}")
    print(f"  held although fully supported (extra clinician work): {fn}")
    print(f"  held and not fully supported (correctly held): {tn}")
    if n:
        bad = fp + tn
        print(f"\nFalse release rate: {fp}/{bad} = {fp / bad:.0%} of the weak bullets got through" if bad else "")
        print(f"Release rate: {(tp + fp) / n:.0%} of bullets would skip the clinician")
    for case, text, g in misses:
        print(f"  false release - case {case}, hand grade {g}: {text[:90]}")


if __name__ == "__main__":
    main()
