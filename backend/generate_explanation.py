"""
Step 2: retrieve passages, then ask Groq to write a plain-language explanation
that uses ONLY those passages.

Setup (once):
  pip install groq

Set your key in the terminal (PowerShell), every new terminal window:
  $env:GROQ_API_KEY="paste_your_key_here"

Run:
  python generate_explanation.py lap_cholecystectomy "55-year-old with type 2 diabetes"
"""
import os
import re
import sys

from groq import Groq

from kb_retrieval import collection  # reuses your existing index

import checks

MODEL = "openai/gpt-oss-20b"
TOP_K = 6
MAX_PASSAGES = 11

SYSTEM_PROMPT = """You write patient-friendly explanations of surgical procedures
to help a patient (and their clinician) prepare for an informed-consent conversation.

STRICT RULES:
1. Use ONLY the numbered source passages provided. Do not add facts from your own knowledge.
2. After every factual sentence, cite the passage number like [1] or [2][4].
3. If the passages do not cover something, write exactly: "Not covered in the provided sources."
4. Write at about an 8th-grade reading level. Short sentences. Explain medical words.
5. Never give personal medical advice or say what the patient should decide.
6. Use the patient profile only to point out where the sources mention a related risk.
   Do not guess about the patient beyond what the sources say.

7. Write every section as short bullet points, one fact per bullet.
   EVERY bullet must end with its own citation like [3]. One citation per fact.
8. Do not mention a risk, number, time period, or treatment unless a passage says it.
9. In "Possible risks", list EVERY risk that appears in the passages, one per bullet.
   Do not shorten this list. Keep the consequence a passage states for a risk
   (for example, if a passage says a risk can make someone unable to father children,
   or can cause testicular atrophy, say so in that bullet).
10. Other sections: at most 5 bullets each.
11. Skip information that applies only to children unless the patient profile says the patient is a child.
12. Do NOT put warning signs under "Possible risks". Symptoms that tell the patient to call
    the surgeon (fever, chills, drainage, spreading redness, vomiting, shortness of breath,
    pain not relieved by medicine) go under "Warning signs after surgery" instead.
13. Leave out details that apply only to a different sex than the patient
    (for example, do not mention the labia for a male patient).
14. Keep the exact strength of the source's wording. Do not soften or strengthen it:
    "unable" stays "unable", "larger cut" stays "larger", "may" stays "may".
    Do not add detail that the passage does not state (for example "confined to the prostate").
15. Every bullet must make sense on its own. Never start a bullet with "These", "They" or "Those".
    Name the thing instead.
16. In "Alternatives", list ONLY options that a passage names as a choice for this condition.
    Never add an option that no passage describes. If no passage names any, write:
    "Not covered in the provided sources."
17. In "Possible benefits", list ONLY benefits that a passage states in words.
    Never infer a benefit. If no passage states one, write "Not covered in the provided sources."

Write these sections with these exact headings:
What the surgery is
Why it is done
Possible benefits
Possible risks
Warning signs after surgery
Alternatives
What this means for this patient
Questions to ask your surgeon

Under "What this means for this patient":
- The message contains a PROFILE CHECK that a computer program already ran on the passages.
  Trust it. Write ONE bullet per profile item, in the same order. Start each bullet with the
  item name and a colon, for example "smoking: ...". Never use angle brackets like <age>.
- If the item says NO PASSAGE, write exactly the sentence it gives you, and nothing else for that item.
- If the item lists sentences from the sources, write ONE plain bullet that says what those
  sentences say about this kind of patient, using ONLY their content, and cite the
  passage number(s) shown, like [3]. If the sentences say nothing about how the item affects
  the patient or the surgery, write: "The provided sources do not mention <item>."
  Sentences that only say how likely someone is to GET the disease, or that are about a
  different treatment (for example hormone therapy or radiation), are not about this surgery:
  for those, write the "do not mention" sentence.
- Never start a bullet with "The patient is...". Never repeat the profile or the program's wording.
- Do not add other items. Never use outside knowledge here.

If the message includes a SCOPE NOTE, follow it for every section, especially "Alternatives".

Under "Questions to ask your surgeon" write AT MOST 5 questions, then stop.
Do not repeat questions. Do not write anything after the fifth question.
"""


def retrieve(procedure, question, k=TOP_K):
    res = collection.query(
        query_texts=[question], n_results=k, where={"procedure": procedure}
    )
    return list(zip(res["documents"][0], res["metadatas"][0]))


RISK = r"(?:more likely|higher risk|greater risk|increased risk|at risk|risk)"

# (label, pattern that finds the item in the PROFILE, pattern that finds it in the SOURCES)
PROFILE_TERMS = [
    ("age", r"\d+\s*-?\s*(year|yr)|\bage\b|elderly|\bolder\b",
     r"\bage\b|\baged\b|\bolder\b|\belderly\b|\byounger\b|\bover (40|50|60|65|70)\b"),
    # Sex only counts when a sentence links it to a risk (not just "both men and women...")
    ("female sex", r"\bwom[ae]n\b|\bfemale\b",
     RISK + r"[^.]{0,80}\b(wom[ae]n|females?)\b|\b(wom[ae]n|females?)\b[^.]{0,80}" + RISK),
    ("male sex", r"\bman\b|\bmale\b|\bmen\b",
     RISK + r"[^.]{0,80}\b(men|males?)\b|\b(men|males?)\b[^.]{0,80}" + RISK),
    ("type 2 diabetes", r"diabet",
     r"diabet|blood sugar|glucose|insulin"),
    ("smoking", r"smok|tobacco|cigarette",
     r"smok|tobacco|cigarette|nicotine"),
    ("obesity", r"obes|overweight|\bbmi\b",
     r"obes|overweight|\bbmi\b"),
    ("heart disease", r"heart|cardiac|coronary",
     r"heart|cardiac|coronary"),
    ("high blood pressure", r"hypertens|high blood pressure",
     r"blood pressure|hypertens"),
    ("blood thinners", r"blood thinner|anticoag|warfarin|aspirin|clopidogrel",
     r"blood thinner|anticoag|warfarin|aspirin|clopidogrel"),
    ("lung disease", r"asthma|copd|lung",
     r"asthma|copd|lung|pneumonia"),
    ("urinary or prostate problems", r"prostate|urinary|urination",
     r"prostate|urinat|urinary"),
    ("previous surgery", r"previous surg|prior surg|earlier surg|abdominal surg",
     r"previous|prior|earlier surg|scar tissue"),
]


def add_profile_passages(procedure, profile, passages, seen):
    """Pull in up to 2 extra passages per profile item, if the knowledge base mentions it."""
    pool = collection.get(where={"procedure": procedure})
    pool = list(zip(pool["documents"], pool["metadatas"]))
    for label, in_profile, in_source in PROFILE_TERMS:
        if not re.search(in_profile, profile.lower()):
            continue
        extra = 0
        for text, meta in pool:
            if extra >= 2:
                break
            if text not in seen and re.search(in_source, text, re.I):
                seen.add(text)
                passages.append((text, meta))
                extra += 1


SKIP_START = re.compile(r"^(these|they|those|this|it)\b", re.I)
OTHER_TREATMENT = re.compile(
    r"hormone|androgen|radiation|radiotherapy|brachytherapy|chemotherapy", re.I)
DEFINITION = re.compile(r"\b(is|are) (a|an) [^.]{0,40}\b(surgery|operation|procedure)\b", re.I)


def usable_sentence(s):
    """Skip sentences that would give the AI nothing useful about THIS patient and THIS surgery."""
    return not (SKIP_START.match(s) or OTHER_TREATMENT.search(s) or DEFINITION.search(s))


def matching_sentence(text, pattern):
    """Return the first usable sentence in the passage that matches the pattern (or None)."""
    for s in re.split(r"(?<=[.!?])\s+", text):
        if re.search(pattern, s, re.I) and usable_sentence(s.strip()):
            return " ".join(s.split())[:240]
    return None


def profile_check(profile, passages):
    """Plain code (not the AI) finds the real sentences that mention each profile item."""
    lines = []
    for label, in_profile, in_source in PROFILE_TERMS:
        if not re.search(in_profile, profile.lower()):
            continue
        found = []
        for i, (t, m) in enumerate(passages, 1):
            s = matching_sentence(t, in_source)
            if s and s not in [x[1] for x in found]:
                found.append((i, s))
            if len(found) == 3:
                break
        if found:
            lines.append(f"- {label}: sentences found in the sources:")
            for i, s in found:
                lines.append(f'    [{i}] "{s}"')
        else:
            lines.append(f'- {label}: NO PASSAGE. Write exactly: "The provided sources do not mention {label}."')
    if not lines:
        return NO_ITEMS_CHECK
    return "\n".join(lines)


# Optional per-procedure note that keeps the explanation about the right condition
SCOPE_NOTES = {
    "robotic_prostatectomy": (
        "This explanation is about robotic radical prostatectomy to treat PROSTATE CANCER. "
        "Ignore passages that are only about an enlarged prostate (BPH), simple prostatectomy, "
        "TURP, laser PVP or HoLEP, unless the patient profile mentions BPH or an enlarged prostate. "
        "Do not mention other prostate conditions at all. "
        "In 'Alternatives', list ONLY the prostate cancer treatment options that a passage "
        "describes (for example radiation therapy or brachytherapy, if a passage describes them), "
        "plus other ways of doing the surgery (open or laparoscopic) if a passage describes them. "
        "Do not add any option that no passage describes."
    ),
}


NO_ITEMS_TEXT = "No details in this patient's profile matched the source passages."
NO_ITEMS_CHECK = f'- (no recognized profile items) Write exactly one bullet: "{NO_ITEMS_TEXT}"'

DISCLAIMER = "DRAFT ONLY - must be reviewed and approved by a clinician."


def parse_answer(answer):
    """Turn the AI's text into data: sections -> items -> text + citation numbers."""
    sections, current = [], None
    for raw in (answer or "").splitlines():
        line = raw.strip()
        if not line:
            continue
        m = re.match(r"^(?:\*\*(.+?)\*\*|#{1,4}\s*(.+?))\s*:?$", line)
        if m:
            current = {"title": (m.group(1) or m.group(2)).strip(), "items": []}
            sections.append(current)
            continue
        if current is None:
            continue
        text = re.sub(r"^(?:[-*•]\s+|\d+[.)]\s+)", "", line)
        cites = [int(n) for n in re.findall(r"\[(\d+)\]", text)]
        # remove every [n] marker, also ones the model put before the final period
        clean = re.sub(r"\s*\[\d+\]", "", text).strip()
        clean = re.sub(r"\s+([.,;:])", r"\1", clean)
        if clean:
            current["items"].append({"text": clean, "cites": cites})
    return sections


def run(procedure, profile):
    """Do the whole job and return the result as data (used by the command line AND the web API)."""
    key = os.environ.get("GROQ_API_KEY")
    if not key:
        raise RuntimeError("No GROQ_API_KEY found. Set it first (see the top of this file).")
    if not collection.get(where={"procedure": procedure}, limit=1)["ids"]:
        raise ValueError(f"Unknown procedure: {procedure}")

    # Several searches so risks, benefits and alternatives are all covered
    queries = [
        f"what is {procedure.replace('_', ' ')} surgery",
        "risks and complications",
        "when to call your doctor, warning signs and symptoms after surgery",
        "benefits and recovery",
        "alternatives to surgery and watchful waiting",
        f"{profile} risks, smoking, diabetes, age and other health conditions",
    ]
    seen, passages = set(), []
    for q in queries:
        for text, meta in retrieve(procedure, q, k=6 if "risks" in q else 3):
            if text not in seen:
                seen.add(text)
                passages.append((text, meta))

    # Keep the request small (Groq free tier: 8000 tokens per minute).
    # Profile passages are reserved first; the rest are cut from the end.
    extras = []
    add_profile_passages(procedure, profile, extras, set(seen))
    extras = extras[:3]
    passages = passages[:MAX_PASSAGES - len(extras)] + extras
    check = profile_check(profile, passages)

    numbered = "\n\n".join(
        f"[{i}] (Source: {m['source']})\n{t}" for i, (t, m) in enumerate(passages, 1)
    )
    scope = SCOPE_NOTES.get(procedure)
    scope_text = f"SCOPE NOTE: {scope}\n\n" if scope else ""
    user_msg = (
        f"Procedure: {procedure.replace('_', ' ')}\n"
        f"Patient profile (synthetic): {profile}\n\n"
        f"{scope_text}"
        f"PROFILE CHECK (done by a program):\n{check}\n\n"
        f"SOURCE PASSAGES:\n{numbered}"
    )

    client = Groq(api_key=key)
    resp = client.chat.completions.create(
        model=MODEL,
        temperature=0.2,
        max_completion_tokens=3000,
        reasoning_effort="low",
        messages=[
            {"role": "system", "content": SYSTEM_PROMPT},
            {"role": "user", "content": user_msg},
        ],
    )
    choice = resp.choices[0]
    answer = choice.message.content or ""

    sections = parse_answer(answer)
    removed = checks.strip_wrong_sex(sections, profile)   # bullets about the other sex
    if check == NO_ITEMS_CHECK:                            # fixed wording instead of AI wording
        for sec in sections:
            if sec["title"].lower().startswith("what this means"):
                sec["items"] = [{"text": NO_ITEMS_TEXT, "cites": []}]

    return {
        "removed_items": removed,
        "procedure": procedure,
        "profile": profile,
        "model": MODEL,
        "finish_reason": choice.finish_reason,
        "answer_text": answer,
        "sections": sections,
        "sources": [
            {"id": i, "source": m["source"], "text": t}
            for i, (t, m) in enumerate(passages, 1)
        ],
        "profile_check": check,
        "disclaimer": DISCLAIMER,
    }


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        return
    procedure, profile = sys.argv[1], sys.argv[2]
    try:
        result = run(procedure, profile)
    except (RuntimeError, ValueError) as e:
        print(e)
        return

    out = []
    if not result["answer_text"].strip():
        out.append(f"[Empty answer. finish_reason = {result['finish_reason']}]")
        out.append("Try raising max_completion_tokens in this file and run again.")
    else:
        out.append(result["answer_text"])
    out.append("\n--- SOURCES ---")
    for s in result["sources"]:
        out.append(f"[{s['id']}] {s['source']}: {s['text'][:90]}...")
    out.append("\n" + DISCLAIMER)
    report = "\n".join(out)

    # Save a clean UTF-8 copy, then show it on screen (special characters made safe)
    filename = f"out_{procedure}.txt"
    with open(filename, "w", encoding="utf-8") as f:
        f.write(report)
    print(report.encode("ascii", "replace").decode("ascii"))
    print(f"\nSaved to {filename}")


if __name__ == "__main__":
    main()
