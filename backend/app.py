"""
Flask backend for the Surgical Consent & Risk Explainer.

Run:
  pip install flask
  python app.py
Then open http://127.0.0.1:5001/api/health in your browser.

Two ways in:
  Clinician path:  generate (AI draft) -> clinician edits -> approve / reject      (/api/explanations)
  Patient path:    patient asks -> AI writes -> AI VERIFIER checks every statement  (/api/patient/...)
                   -> verified statements are shown to the patient straight away
                   -> anything doubtful is HELD and goes to the clinician queue
A clinician also signs off each procedure's source material once (/api/procedures/<id>/signoff),
and a random share of auto-released cases is sent to the clinician as a spot check.
Everything is stored in SQLite (consent_explainer.db) with an audit log.

Settings (environment variables, all optional):
  REQUIRE_SOURCE_SIGNOFF=1   (default) auto-release only for procedures whose sources a clinician signed off
  SPOT_CHECK_RATE=0.2        share of auto-released cases sent to a clinician anyway
  PATIENT_LIMIT_PER_HOUR=10  how many patient requests one computer may make per hour
"""
import hashlib
import json
import os
import random
import secrets
import sqlite3
import time
from datetime import datetime, timezone

from flask import Flask, Response, jsonify, request

import checks
import generate_explanation as ge
import handout
import procedures as procs
import verifier

DB_FILE = "consent_explainer.db"
REQUIRE_SOURCE_SIGNOFF = os.environ.get("REQUIRE_SOURCE_SIGNOFF", "1") != "0"
SPOT_CHECK_RATE = float(os.environ.get("SPOT_CHECK_RATE", "0.2"))
PATIENT_LIMIT_PER_HOUR = int(os.environ.get("PATIENT_LIMIT_PER_HOUR", "10"))

PATIENT_NOTICE = (
    "This is general education to help you prepare for a conversation with your surgeon. "
    "It is not medical advice and it does not replace informed consent. "
    "If you have an emergency, call your local emergency number."
)

app = Flask(__name__)


# ---------------------------------------------------------------- database
def db():
    conn = sqlite3.connect(DB_FILE)
    conn.row_factory = sqlite3.Row
    return conn


def init_db():
    with db() as conn:
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS explanations (
                id            INTEGER PRIMARY KEY AUTOINCREMENT,
                procedure     TEXT NOT NULL,
                profile       TEXT NOT NULL,
                status        TEXT NOT NULL DEFAULT 'draft',  -- draft | edited | approved | rejected
                model         TEXT,
                ai_sections   TEXT NOT NULL,                  -- JSON: what the AI wrote (never changed)
                final_sections TEXT NOT NULL,                 -- JSON: what the clinician sees / approves
                sources       TEXT NOT NULL,                  -- JSON: numbered source passages
                profile_check TEXT,
                reviewer      TEXT,
                reviewer_note TEXT,
                created_at    TEXT NOT NULL,
                updated_at    TEXT NOT NULL,
                reviewed_at   TEXT
            )
            """
        )
        # columns added for the patient path (safe to run on an older database)
        have = {r["name"] for r in conn.execute("PRAGMA table_info(explanations)")}
        for col, ddl in [
            ("source", "TEXT NOT NULL DEFAULT 'clinician'"),   # clinician | patient
            ("public_token", "TEXT"),                          # secret link for the patient
            ("held", "TEXT NOT NULL DEFAULT '[]'"),            # JSON: statements held for a clinician
            ("verification", "TEXT"),                          # JSON: what the verifier found
            ("spot_check", "INTEGER NOT NULL DEFAULT 0"),
        ]:
            if col not in have:
                conn.execute(f"ALTER TABLE explanations ADD COLUMN {col} {ddl}")
        conn.execute(
            """CREATE TABLE IF NOT EXISTS audit_log (
                id INTEGER PRIMARY KEY AUTOINCREMENT, explanation_id INTEGER NOT NULL,
                event TEXT NOT NULL, detail TEXT, at TEXT NOT NULL)"""
        )
        conn.execute(
            """CREATE TABLE IF NOT EXISTS procedure_signoff (
                procedure TEXT PRIMARY KEY, reviewer TEXT NOT NULL, note TEXT,
                kb_hash TEXT NOT NULL, signed_at TEXT NOT NULL)"""
        )


def now():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def row_to_dict(row, full=True):
    d = {
        "id": row["id"],
        "procedure": row["procedure"],
        "procedure_name": procs.load().get(row["procedure"], row["procedure"]),
        "profile": row["profile"],
        "status": row["status"],
        "model": row["model"],
        "reviewer": row["reviewer"],
        "created_at": row["created_at"],
        "updated_at": row["updated_at"],
        "reviewed_at": row["reviewed_at"],
        "source": row["source"],
        "spot_check": bool(row["spot_check"]),
        "needs_review": needs_review(row),
        "held_count": len(json.loads(row["held"] or "[]")),
    }
    if full:
        final = json.loads(row["final_sections"])
        srcs = json.loads(row["sources"])
        report = checks.analyze(final, srcs, row["profile"])
        flags = list(report["flags"])
        seen = {(f["section"], f["index"]) for f in flags}
        for h in json.loads(row["held"] or "[]"):          # statements the verifier / checks held
            if (h["section"], h["index"]) not in seen:
                flags.append({"section": h["section"], "index": h["index"],
                              "kind": h["kind"], "note": h["note"]})
        d.update(
            {
                "reading_grade": report["grade"],
                "flags": flags,
                "verification": json.loads(row["verification"]) if row["verification"] else None,
                "sections": final,
                "ai_sections": json.loads(row["ai_sections"]),
                "sources": srcs,
                "profile_check": row["profile_check"],
                "reviewer_note": row["reviewer_note"],
                "disclaimer": ge.DISCLAIMER,
            }
        )
    return d


def needs_review(row):
    """Is this case waiting for a clinician?"""
    if row["status"] in ("draft", "edited"):
        return True
    return row["status"] == "auto_released" and bool(row["spot_check"])


def audit(conn, explanation_id, event, detail=""):
    conn.execute(
        "INSERT INTO audit_log (explanation_id, event, detail, at) VALUES (?, ?, ?, ?)",
        (explanation_id, event, detail, now()),
    )


def kb_hash(procedure):
    """Fingerprint of a procedure's source passages. Changes when sources are added or edited."""
    pool = ge.collection.get(where={"procedure": procedure})
    h = hashlib.sha256()
    for t in sorted(pool.get("documents") or []):
        h.update(t.encode("utf-8"))
    return h.hexdigest()[:16]


def signoff_state(procedure):
    """none = never signed, stale = sources changed since sign-off, current = valid."""
    with db() as conn:
        r = conn.execute("SELECT * FROM procedure_signoff WHERE procedure = ?", (procedure,)).fetchone()
    if not r:
        return {"state": "none", "reviewer": None, "signed_at": None, "note": None}
    state = "current" if r["kb_hash"] == kb_hash(procedure) else "stale"
    return {"state": state, "reviewer": r["reviewer"], "signed_at": r["signed_at"], "note": r["note"]}


def error(message, code=400):
    return jsonify({"error": message}), code


def get_row(explanation_id):
    with db() as conn:
        return conn.execute(
            "SELECT * FROM explanations WHERE id = ?", (explanation_id,)
        ).fetchone()


# -------------------------------------------------------------------- CORS
# Lets the Flutter web app (running on another port) call this API during development.
@app.after_request
def add_cors_headers(resp):
    resp.headers["Access-Control-Allow-Origin"] = "*"
    resp.headers["Access-Control-Allow-Headers"] = "Content-Type"
    resp.headers["Access-Control-Allow-Methods"] = "GET, POST, PUT, DELETE, OPTIONS"
    return resp


@app.route("/api/<path:_any>", methods=["OPTIONS"])
def preflight(_any):
    return ("", 204)


# ------------------------------------------------------------------ routes
@app.get("/api/health")
def health():
    return jsonify({"status": "ok"})


@app.get("/api/procedures")
def procedures():
    out = []
    for k, v in procs.load().items():
        try:
            so = signoff_state(k)
        except Exception:          # procedure folder exists but is not indexed yet
            so = {"state": "none", "reviewer": None, "signed_at": None, "note": None}
        out.append({"id": k, "name": v, "signoff": so})
    return jsonify(out)


@app.post("/api/procedures/<proc_id>/signoff")
def signoff(proc_id):
    """A clinician confirms the SOURCE material for one procedure (once, not per patient)."""
    if proc_id not in procs.load():
        return error("Unknown procedure", 404)
    body = request.get_json(silent=True) or {}
    reviewer = (body.get("reviewer") or "").strip()
    note = (body.get("note") or "").strip()
    if not reviewer:
        return error("reviewer (the clinician's name) is required")
    if not ge.collection.get(where={"procedure": proc_id}, limit=1)["ids"]:
        return error("This procedure has no indexed sources yet. Run: python kb_retrieval.py build")
    with db() as conn:
        conn.execute(
            """INSERT OR REPLACE INTO procedure_signoff (procedure, reviewer, note, kb_hash, signed_at)
               VALUES (?, ?, ?, ?, ?)""",
            (proc_id, reviewer, note, kb_hash(proc_id), now()),
        )
    return jsonify(signoff_state(proc_id))


@app.post("/api/explanations")
def create_explanation():
    """Generate a new AI draft. Takes a few seconds."""
    body = request.get_json(silent=True) or {}
    procedure = (body.get("procedure") or "").strip()
    profile = (body.get("profile") or "").strip()
    if procedure not in procs.load():
        return error(f"procedure must be one of: {', '.join(procs.load())}")
    if not profile or len(profile) > 300:
        return error("profile is required (max 300 characters), e.g. '55-year-old man who smokes'")

    try:
        result = ge.run(procedure, profile)
    except (RuntimeError, ValueError) as e:
        return error(str(e), 500)
    except Exception as e:  # model/network problems
        return error(f"Generation failed: {e}", 502)

    if not result["sections"]:
        return error("The AI returned an empty answer. Please try again.", 502)

    sections = json.dumps(result["sections"])
    with db() as conn:
        cur = conn.execute(
            """INSERT INTO explanations
               (procedure, profile, status, model, ai_sections, final_sections,
                sources, profile_check, created_at, updated_at)
               VALUES (?, ?, 'draft', ?, ?, ?, ?, ?, ?, ?)""",
            (
                procedure, profile, result["model"], sections, sections,
                json.dumps(result["sources"]), result["profile_check"], now(), now(),
            ),
        )
        new_id = cur.lastrowid
        audit(conn, new_id, "generated", f"clinician path, model {result['model']}")
    return jsonify(row_to_dict(get_row(new_id))), 201


@app.get("/api/explanations")
def list_explanations():
    status = request.args.get("status")
    query, args = "SELECT * FROM explanations", ()
    if status:
        query += " WHERE status = ?"
        args = (status,)
    query += " ORDER BY id DESC"
    with db() as conn:
        rows = conn.execute(query, args).fetchall()
    return jsonify([row_to_dict(r, full=False) for r in rows])


@app.get("/api/explanations/<int:explanation_id>")
def get_explanation(explanation_id):
    row = get_row(explanation_id)
    if not row:
        return error("Not found", 404)
    return jsonify(row_to_dict(row))


@app.get("/api/explanations/<int:explanation_id>/handout.pdf")
def handout_pdf(explanation_id):
    """Patient handout. Only approved explanations can be turned into one."""
    row = get_row(explanation_id)
    if not row:
        return error("Not found.", 404)
    if row["status"] != "approved":
        return error("Only approved explanations can be turned into a handout.", 409)
    pdf = handout.build_pdf(row_to_dict(row))
    return Response(
        pdf, mimetype="application/pdf",
        headers={"Content-Disposition": f'inline; filename="handout-case-{explanation_id}.pdf"'},
    )


def valid_sections(sections):
    if not isinstance(sections, list) or not sections:
        return False
    for s in sections:
        if not isinstance(s, dict) or not isinstance(s.get("title"), str):
            return False
        if not isinstance(s.get("items"), list):
            return False
        for item in s["items"]:
            if not isinstance(item, dict) or not isinstance(item.get("text"), str):
                return False
            if not all(isinstance(c, int) for c in item.get("cites", [])):
                return False
    return True


@app.put("/api/explanations/<int:explanation_id>")
def edit_explanation(explanation_id):
    """Clinician edits the text. The original AI draft is kept untouched."""
    row = get_row(explanation_id)
    if not row:
        return error("Not found", 404)
    if row["status"] in ("approved", "rejected"):
        return error(f"This explanation is already {row['status']} and can't be edited.", 409)
    was_auto = row["status"] == "auto_released"
    body = request.get_json(silent=True) or {}
    sections = body.get("sections")
    if not valid_sections(sections):
        return error("sections must be a list of {title, items:[{text, cites}]}")
    with db() as conn:
        conn.execute(
            "UPDATE explanations SET final_sections = ?, status = 'edited', updated_at = ? WHERE id = ?",
            (json.dumps(sections), now(), explanation_id),
        )
        audit(conn, explanation_id, "edited",
              "edited by a clinician; withdrawn from the patient until approved" if was_auto else "edited")
    return jsonify(row_to_dict(get_row(explanation_id)))


def review(explanation_id, new_status):
    row = get_row(explanation_id)
    if not row:
        return error("Not found", 404)
    if row["status"] in ("approved", "rejected"):
        return error(f"This explanation is already {row['status']}.", 409)
    body = request.get_json(silent=True) or {}
    reviewer = (body.get("reviewer") or "").strip()
    note = (body.get("note") or "").strip()
    if not reviewer:
        return error("reviewer (the clinician's name) is required")
    if new_status == "rejected" and not note:
        return error("A note explaining the rejection is required")
    with db() as conn:
        conn.execute(
            """UPDATE explanations SET status = ?, reviewer = ?, reviewer_note = ?,
               reviewed_at = ?, updated_at = ? WHERE id = ?""",
            (new_status, reviewer, note, now(), now(), explanation_id),
        )
        audit(conn, explanation_id, new_status, f"{reviewer}: {note}".strip(": "))
    return jsonify(row_to_dict(get_row(explanation_id)))


@app.post("/api/explanations/<int:explanation_id>/approve")
def approve(explanation_id):
    return review(explanation_id, "approved")


@app.post("/api/explanations/<int:explanation_id>/reject")
def reject(explanation_id):
    return review(explanation_id, "rejected")


# ================================================================ PATIENT PATH
_hits = {}   # ip -> [timestamps]; a simple guard so one computer cannot burn the AI quota


def rate_limited(ip):
    cutoff = time.time() - 3600
    recent = [t for t in _hits.get(ip, []) if t > cutoff]
    if len(recent) >= PATIENT_LIMIT_PER_HOUR:
        _hits[ip] = recent
        return True
    recent.append(time.time())
    _hits[ip] = recent
    return False


def audit_label(row):
    """What the patient is told about how this was checked."""
    return {
        "approved": "Checked by a clinician",
        "auto_released": "Checked by AI against its sources",
    }.get(row["status"])


def patient_view(row):
    """The patient sees only what is safe to show. This is the single place that decides it."""
    status = row["status"]
    sections_all = json.loads(row["final_sections"])
    held = {(h["section"], h["index"]) for h in json.loads(row["held"] or "[]")}

    if status == "approved":
        state, visible = "clinician_approved", sections_all
        message = "A clinician checked this explanation."
    elif status == "auto_released":
        state, visible = "ai_checked", sections_all
        message = ("An AI checked every statement against its source. "
                   "A clinician has not read this explanation. Please go over it with your surgeon.")
    elif status == "draft" and row["source"] == "patient" and REQUIRE_SOURCE_SIGNOFF \
            and signoff_state(row["procedure"])["state"] != "current":
        state, visible = "waiting", []
        message = ("A clinician has not yet signed off the source material for this procedure. "
                   "Please ask your care team about this procedure.")
    elif status == "draft" and row["source"] == "patient":
        visible = [
            {"title": s["title"],
             "items": [it for i, it in enumerate(s["items"]) if (s["title"], i) not in held],
             "held": sum(1 for i, _ in enumerate(s["items"]) if (s["title"], i) in held)}
            for s in sections_all
        ]
        has_text = any(s["items"] for s in visible)
        state = "partly_held" if has_text else "waiting"
        message = ("A clinician is checking some statements before they can be shown. "
                   "What you see below was already checked by AI."
                   if has_text else
                   "A clinician needs to check this explanation before it can be shown. "
                   "Please ask your care team.")
        if not has_text:
            visible = []
    elif status == "rejected":
        state, visible = "withdrawn", []
        message = "A clinician withdrew this explanation. Please talk to your care team."
    else:   # edited and not yet approved
        state, visible = "waiting", []
        message = "A clinician is updating this explanation. Please check back soon."

    used = {c for s in visible for it in s["items"] for c in it.get("cites", [])}
    sources = [s for s in json.loads(row["sources"]) if s["id"] in used]
    visible = [s for s in visible if s["items"] or s.get("held")]
    so = signoff_state(row["procedure"])
    return {
        "token": row["public_token"],
        "procedure": row["procedure"],
        "procedure_name": procs.load().get(row["procedure"], row["procedure"]),
        "profile": row["profile"],
        "state": state,
        "message": message,
        "label": audit_label(row),
        "sections": visible,
        "sources": sources,
        "source_review": so,
        "created_at": row["created_at"],
        "notice": PATIENT_NOTICE,
        "can_download": state in ("clinician_approved", "ai_checked"),
    }


def get_by_token(token):
    with db() as conn:
        return conn.execute(
            "SELECT * FROM explanations WHERE public_token = ? AND source = 'patient'", (token,)
        ).fetchone()


@app.post("/api/patient/explain")
def patient_explain():
    """Patient picks a procedure and describes themselves. AI writes, verifier checks, triage decides."""
    body = request.get_json(silent=True) or {}
    procedure = (body.get("procedure") or "").strip()
    profile = (body.get("profile") or "").strip()
    if procedure not in procs.load():
        return error("Please choose a procedure from the list.")
    if not profile or len(profile) > 300:
        return error("Please describe yourself in a few words (max 300 characters), "
                     "for example '55-year-old man who smokes'.")
    if rate_limited(request.remote_addr or "?"):
        return error("Too many requests from this computer. Please try again later.", 429)

    try:
        result = ge.run(procedure, profile)
    except (RuntimeError, ValueError) as e:
        return error(str(e), 500)
    except Exception as e:
        return error(f"Something went wrong while writing the explanation: {e}", 502)
    if not result["sections"]:
        return error("The AI returned an empty answer. Please try again.", 502)

    verification = verifier.verify(result["sections"], result["sources"])
    held = verifier.triage(result["sections"], result["sources"], profile, verification)

    reasons = []
    if held:
        reasons.append(f"{len(held)} statement(s) held")
    signed = signoff_state(procedure)["state"] == "current"
    if REQUIRE_SOURCE_SIGNOFF and not signed:
        reasons.append("sources not signed off by a clinician")
    spot = random.random() < SPOT_CHECK_RATE
    released = not reasons
    status = "auto_released" if released else "draft"

    v_summary = {
        "ok": verification["ok"], "model": verification["model"], "error": verification["error"],
        "counts": {k: sum(1 for v in verification["verdicts"].values() if v["verdict"] == k)
                   for k in ("supported", "partial", "unsupported", "unverified")},
    }
    sections = json.dumps(result["sections"])
    token = secrets.token_urlsafe(12)
    with db() as conn:
        cur = conn.execute(
            """INSERT INTO explanations
               (procedure, profile, status, model, ai_sections, final_sections, sources,
                profile_check, created_at, updated_at, source, public_token, held,
                verification, spot_check)
               VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, 'patient', ?, ?, ?, ?)""",
            (procedure, profile, status, result["model"], sections, sections,
             json.dumps(result["sources"]), result["profile_check"], now(), now(),
             token, json.dumps(held), json.dumps(v_summary), int(released and spot)),
        )
        new_id = cur.lastrowid
        audit(conn, new_id, "generated", f"patient path, writer {result['model']}")
        audit(conn, new_id, "verified",
              f"verifier {verification['model']}: {v_summary['counts']}"
              + (f"; error: {verification['error']}" if verification["error"] else ""))
        if released:
            audit(conn, new_id, "auto_released", "all statements passed" +
                  ("; spot check queued" if spot else ""))
        else:
            audit(conn, new_id, "held", "; ".join(reasons))
    return jsonify(patient_view(get_row(new_id))), 201


@app.get("/api/patient/explanations/<token>")
def patient_get(token):
    row = get_by_token(token)
    if not row:
        return error("Not found", 404)
    return jsonify(patient_view(row))


@app.get("/api/patient/explanations/<token>/handout.pdf")
def patient_handout(token):
    row = get_by_token(token)
    if not row:
        return error("Not found", 404)
    view = patient_view(row)
    if not view["can_download"]:
        return error("This explanation can't be downloaded yet.", 409)
    if row["status"] == "approved":
        line = (f"Reviewed and approved by {row['reviewer']} on {(row['reviewed_at'] or '')[:10]}")
        closing = None
    else:
        line = "Checked by AI against its sources. Not yet read by a clinician."
        closing = ("This handout was written by an AI system from the sources listed above and each "
                   "statement was checked by a second AI. A clinician has not read it. It does not "
                   "replace a conversation with your surgeon. Ask your surgeon about anything that "
                   "is unclear or that does not fit your situation.")
    d = {"id": row["id"], "procedure_name": view["procedure_name"], "profile": row["profile"],
         "sections": view["sections"], "sources": view["sources"],
         "review_line": line, "closing": closing}
    return Response(
        handout.build_pdf(d), mimetype="application/pdf",
        headers={"Content-Disposition": f'inline; filename="handout-{row["id"]}.pdf"'},
    )


def delete_cases(ids):
    """Remove cases and their audit rows. Used for cleaning up test cases."""
    with db() as conn:
        n = 0
        for i in ids:
            conn.execute("DELETE FROM audit_log WHERE explanation_id = ?", (i,))
            n += conn.execute("DELETE FROM explanations WHERE id = ?", (i,)).rowcount
    return n


@app.post("/api/explanations/delete")
def delete_many():
    body = request.get_json(silent=True) or {}
    ids = body.get("ids")
    if not isinstance(ids, list) or not ids or len(ids) > 200 \
            or not all(isinstance(i, int) for i in ids):
        return error("ids must be a list of case numbers (max 200)")
    return jsonify({"deleted": delete_cases(ids)})


@app.delete("/api/explanations/<int:explanation_id>")
def delete_one(explanation_id):
    if not get_row(explanation_id):
        return error("Not found", 404)
    return jsonify({"deleted": delete_cases([explanation_id])})


@app.get("/api/impact")
def impact():
    """Numbers for the Impact page: how much of the work the AI checks took off the clinician."""
    with db() as conn:
        rows = conn.execute("SELECT * FROM explanations WHERE source = 'patient'").fetchall()
        events = {}
        for r in conn.execute("SELECT explanation_id, event, detail FROM audit_log"):
            events.setdefault(r["explanation_id"], []).append((r["event"], r["detail"] or ""))
    names = procs.load()
    out = {
        "cases": {"total": len(rows), "released_auto": 0, "sent_to_clinician": 0,
                  "spot_checks": 0, "approved": 0, "rejected": 0, "waiting_now": 0},
        "statements": {"total": 0, "passed": 0, "partial": 0, "unsupported": 0,
                       "unverified": 0, "held": 0},
        "hold_reasons": {},
        "reading_grade_avg": None,
        "by_procedure": {},
    }
    grades = []
    for r in rows:
        ev = events.get(r["id"], [])
        auto = any(e == "auto_released" for e, _ in ev) or (not ev and r["status"] == "auto_released")
        c = out["cases"]
        if auto:
            c["released_auto"] += 1
            if any("spot check queued" in d for e, d in ev if e == "auto_released") or r["spot_check"]:
                c["spot_checks"] += 1
        else:
            c["sent_to_clinician"] += 1
        if r["status"] == "approved":
            c["approved"] += 1
        elif r["status"] == "rejected":
            c["rejected"] += 1
        if needs_review(r):
            c["waiting_now"] += 1

        sections = json.loads(r["ai_sections"])
        held = json.loads(r["held"] or "[]")
        st = out["statements"]
        # A statement is "passed" when it was checked and nothing held it. Held statements can include
        # items the verifier skips (a safety section is held whole), so total = checked + held-only items.
        claim_keys = {(t, i) for _, t, i, _ in verifier._claims(sections)}
        held_keys = {(h["section"], h["index"]) for h in held}
        st["total"] += len(claim_keys | held_keys)
        st["held"] += len(held_keys)
        st["passed"] += len(claim_keys - held_keys)
        v = json.loads(r["verification"]) if r["verification"] else None
        if v:
            for k in ("partial", "unsupported", "unverified"):
                st[k] += v["counts"].get(k, 0)
        for h in held:
            out["hold_reasons"][h["kind"]] = out["hold_reasons"].get(h["kind"], 0) + 1
        g = checks.analyze(json.loads(r["final_sections"]), json.loads(r["sources"]), r["profile"])["grade"]
        if g is not None:
            grades.append(g)
        p = out["by_procedure"].setdefault(
            r["procedure"], {"id": r["procedure"], "name": names.get(r["procedure"], r["procedure"]),
                             "cases": 0, "released": 0, "held": 0})
        p["cases"] += 1
        p["released" if auto else "held"] += 1
    if grades:
        out["reading_grade_avg"] = round(sum(grades) / len(grades), 1)
    out["by_procedure"] = sorted(out["by_procedure"].values(), key=lambda p: -p["cases"])
    return jsonify(out)


@app.get("/api/explanations/<int:explanation_id>/audit")
def explanation_audit(explanation_id):
    with db() as conn:
        rows = conn.execute(
            "SELECT event, detail, at FROM audit_log WHERE explanation_id = ? ORDER BY id",
            (explanation_id,),
        ).fetchall()
    return jsonify([dict(r) for r in rows])


init_db()

if __name__ == "__main__":
    app.run(host="127.0.0.1", port=5001, debug=False)
