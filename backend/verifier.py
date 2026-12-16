"""
The AI verifier: a SECOND model checks every statement against the passage it cites.

Why a second model? The writer model should not grade its own work. The verifier gets only the
statement and the cited passage(s) and answers: supported / partial / unsupported.

triage() then combines the verifier's verdicts with the plain-code checks in checks.py and decides
which statements may go straight to the patient and which are HELD for a clinician.

The rule is "fail closed": if the verifier cannot run, or its answer is unreadable, or it skips
a statement, nothing is released.

Setup: same GROQ_API_KEY as the writer. Optionally pick another model:
  $env:VERIFIER_MODEL="openai/gpt-oss-120b"
See which models your account can use:   python verifier.py models
"""
import json
import os
import re
import time

import checks

# Tried in this order; a model your Groq account does not have is skipped automatically.
# Prefer a model from a different family than the writer (openai/gpt-oss-20b) so their mistakes
# are less likely to match. Set VERIFIER_MODEL to force one. Run `python verifier.py models`
# to see what your account can use.
CANDIDATES = [m for m in [os.environ.get("VERIFIER_MODEL"),
                          "llama-3.3-70b-versatile", "openai/gpt-oss-120b",
                          "llama-3.1-8b-instant"] if m]
VERIFIER_MODEL = CANDIDATES[0]
_working = {"model": None}
MAX_PASSAGE_CHARS = 1400
RETRIES = 2          # extra tries when Groq says "slow down" (free tier: tokens per minute)
RETRY_WAIT = 25      # seconds

# If any statement in these sections is held, the whole section is held:
# a risk list or warning-sign list with a missing item is worse than no list.
SAFETY_SECTIONS = ("possible risks", "warning signs")

PROMPT = """You are a strict fact-checker for patient information about surgery.

You get numbered CLAIMS. Each claim lists the PASSAGE numbers it cites. For each claim decide
using ONLY the cited passage text (never your own knowledge):

  supported    - the passage states this, including its strength ("may", "unable", "larger")
  partial      - the passage supports part of it, but the claim adds a detail, number, cause,
                 or stronger/weaker wording that the passage does not state
  unsupported  - the passage does not say this, or says something different

Reply with JSON only, in exactly this shape:
{"results":[{"id":1,"verdict":"supported","reason":"short reason, max 15 words"}]}
Include every claim id once."""


def _skip(section_title, text):
    """Statements the verifier does not need to judge."""
    return section_title.lower().startswith("questions") or bool(checks.NO_FACT.search(text))


def _claims(sections):
    out = []   # (n, section_title, index, item)
    n = 0
    for s in sections:
        for i, it in enumerate(s["items"]):
            if _skip(s["title"], it["text"]):
                continue
            n += 1
            out.append((n, s["title"], i, it))
    return out


def _build_message(claims, sources):
    by_id = {s["id"]: s["text"] for s in sources}
    used = sorted({c for _, _, _, it in claims for c in it["cites"] if c in by_id})
    passages = "\n\n".join(f"[{c}] {by_id[c][:MAX_PASSAGE_CHARS]}" for c in used)
    lines = "\n".join(
        f'{n}. "{it["text"]}" (cites: {", ".join(str(c) for c in it["cites"]) or "none"})'
        for n, _, _, it in claims
    )
    return f"PASSAGES:\n{passages}\n\nCLAIMS:\n{lines}"


def _parse(raw):
    """Pull the JSON out of the model's reply. Returns {id: {verdict, reason}} or None."""
    if not raw:
        return None
    m = re.search(r"\{.*\}", raw, re.S)
    if not m:
        return None
    try:
        data = json.loads(m.group(0))
    except ValueError:
        return None
    out = {}
    for r in data.get("results", []):
        try:
            v = str(r.get("verdict", "")).lower().strip()
            if v in ("supported", "partial", "unsupported"):
                out[int(r["id"])] = {"verdict": v, "reason": str(r.get("reason", ""))[:160]}
        except (KeyError, TypeError, ValueError):
            continue
    return out


def _not_found(e):
    t = str(e).lower()
    return "model_not_found" in t or "does not exist" in t or "decommissioned" in t or "404" in t


def _create(client, model, message, json_mode=True):
    kw = dict(
        model=model, temperature=0, max_completion_tokens=3000,
        messages=[{"role": "system", "content": PROMPT}, {"role": "user", "content": message}],
    )
    if json_mode:
        kw["response_format"] = {"type": "json_object"}
    if model.startswith("openai/gpt-oss"):
        kw["reasoning_effort"] = "low"          # keep the answer from being eaten by reasoning
    return client.chat.completions.create(**kw)


def _call(client, message):
    """Try the candidate models in order. Returns (model_used, text)."""
    order = [_working["model"]] if _working["model"] else CANDIDATES
    last = None
    for model in order:
        json_mode = True
        for attempt in range(RETRIES + 1):
            try:
                resp = _create(client, model, message, json_mode)
                _working["model"] = model
                return model, resp.choices[0].message.content or ""
            except Exception as e:                    # rate limit, network, bad request...
                last = e
                low = str(e).lower()
                if _not_found(e):
                    break                              # next model
                if json_mode and "response_format" in low:
                    json_mode = False                  # this model has no JSON mode: ask without
                    continue
                if attempt < RETRIES and ("rate" in low or "429" in low):
                    time.sleep(RETRY_WAIT)
                    continue
                raise RuntimeError(f"verifier call failed: {e}")
    raise RuntimeError(f"verifier call failed: no usable model ({last})")


def verify(sections, sources, client=None):
    """
    Returns {"ok": bool, "model": str, "error": str|None, "verdicts": {(section, index): {...}}}.
    ok=False means the verifier could not judge the statements (nothing should be released).
    """
    claims = _claims(sections)
    result = {"ok": True, "model": VERIFIER_MODEL, "error": None, "verdicts": {}}
    if not claims:
        return result
    try:
        if client is None:
            from groq import Groq
            key = os.environ.get("GROQ_API_KEY")
            if not key:
                raise RuntimeError("no GROQ_API_KEY")
            client = Groq(api_key=key)
        used, raw = _call(client, _build_message(claims, sources))
        result["model"] = used
        parsed = _parse(raw)
    except Exception as e:
        result.update(ok=False, error=str(e))
        return result
    if parsed is None:
        result.update(ok=False, error="verifier answer was not valid JSON")
        return result
    for n, title, i, _ in claims:
        # a claim the verifier skipped counts as unverified, never as supported
        result["verdicts"][(title, i)] = parsed.get(
            n, {"verdict": "unverified", "reason": "The verifier did not judge this statement."}
        )
    return result


def triage(sections, sources, profile, verification):
    """
    Decide what the patient may see. Returns a list of held statements:
      [{"section", "index", "kind", "note"}]   (empty list = everything may be released)
    kind: verifier | weak | nocite | missing | sex | section | unverified
    """
    held = {}

    def hold(title, i, kind, note):
        held.setdefault((title, i), {"section": title, "index": i, "kind": kind, "note": note})

    if not verification["ok"]:
        for s in sections:
            for i, _ in enumerate(s["items"]):
                hold(s["title"], i, "unverified",
                     f"The AI verifier could not run ({verification['error']}).")
        return list(held.values())

    for f in checks.analyze(sections, sources, profile)["flags"]:
        hold(f["section"], f["index"], f["kind"], f["note"])
    for (title, i), v in verification["verdicts"].items():
        if v["verdict"] != "supported":
            label = {"partial": "Only partly supported", "unsupported": "Not supported",
                     "unverified": "Not verified"}[v["verdict"]]
            hold(title, i, "verifier", f"{label} by its cited source. {v['reason']}".strip())

    for s in sections:
        t = s["title"].lower()
        if not any(t.startswith(k) for k in SAFETY_SECTIONS):
            continue
        is_risks = t.startswith("possible risks")
        if is_risks and not s["items"]:
            continue
        if any(h["section"] == s["title"] for h in held.values()):
            for i, _ in enumerate(s["items"]):
                hold(s["title"], i, "section",
                     "Held with the rest of this section: an incomplete safety list is not shown.")
    # a case with no risk section content at all is never auto-released
    risks = [s for s in sections if s["title"].lower().startswith("possible risks")]
    if not risks or not any(s["items"] for s in risks):
        hold("Possible risks", 0, "section", "No risks were listed, so a clinician must check this case.")
    return list(held.values())


if __name__ == "__main__":
    import sys
    if len(sys.argv) > 1 and sys.argv[1] == "models":
        from groq import Groq
        for m in sorted(x.id for x in Groq(api_key=os.environ["GROQ_API_KEY"]).models.list().data):
            print(m)
    else:
        print(__doc__)
