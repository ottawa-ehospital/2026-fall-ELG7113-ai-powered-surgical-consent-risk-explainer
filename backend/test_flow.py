"""End-to-end test of the new flow with a fake writer, fake verifier model and fake Chroma."""
import sys, types, os, json, importlib, shutil, tempfile
os.chdir(tempfile.mkdtemp())
sys.path.insert(0, "/home/claude/work")

# --- fake chromadb collection
class FakeColl:
    def __init__(self): self.docs=["The gallbladder is removed through small cuts. Bile duct injury may occur. Infection is possible. Fever is a warning sign."]
    def get(self, where=None, limit=None):
        return {"ids":["a"], "documents":self.docs, "metadatas":[{"procedure":"lap_cholecystectomy","source":"S"}]}
    def query(self, **k): return {"documents":[self.docs],"metadatas":[[{"procedure":"lap_cholecystectomy","source":"Test source"}]],"distances":[[0.1]]}
kb = types.ModuleType("kb_retrieval"); kb.collection = FakeColl(); sys.modules["kb_retrieval"]=kb
groq = types.ModuleType("groq")
WRITER = {"text": ""}
class FakeGroq:
    def __init__(self, api_key=None):
        self.chat = types.SimpleNamespace(completions=types.SimpleNamespace(create=self.create))
    def create(self, **kw):
        if kw["model"].startswith("openai/gpt-oss"):
            txt = WRITER["text"]
        else:
            txt = VERIFIER["text"]() if callable(VERIFIER["text"]) else VERIFIER["text"]
        msg = types.SimpleNamespace(content=txt)
        return types.SimpleNamespace(choices=[types.SimpleNamespace(message=msg, finish_reason="stop")])
VERIFIER = {"text": ""}
groq.Groq = FakeGroq; sys.modules["groq"]=groq
os.environ["GROQ_API_KEY"]="x"; os.environ["SPOT_CHECK_RATE"]="0"

GOOD = """**What the surgery is**
- The gallbladder is removed through small cuts. [1]
**Possible risks**
- Bile duct injury may occur. [1]
- Infection is possible. [1]
**Warning signs after surgery**
- Fever. [1]
**What this means for this patient**
- No details in this patient's profile matched the source passages.
**Questions to ask your surgeon**
- What are my options?
"""
WRITER["text"] = GOOD
import app
c = app.app.test_client()

def ask():
    return c.post("/api/patient/explain", json={"procedure":"lap_cholecystectomy","profile":"55-year-old man"})

all_ok = '{"results":[{"id":1,"verdict":"supported","reason":"ok"},{"id":2,"verdict":"supported","reason":"ok"},{"id":3,"verdict":"supported","reason":"ok"},{"id":4,"verdict":"supported","reason":"ok"}]}'
VERIFIER["text"] = all_ok

# 1. no sign-off yet -> waiting, nothing shown
r = ask(); j = r.get_json(); assert r.status_code==201, j
assert j["state"]=="waiting" and j["sections"]==[], j
print("1 ok: unsigned procedure -> nothing shown")

# 2. clinician signs off sources -> auto released
s = c.post("/api/procedures/lap_cholecystectomy/signoff", json={"reviewer":"Dr Test"}); assert s.status_code==200, s.get_json()
j = ask().get_json(); assert j["state"]=="ai_checked" and j["sections"], j
tok = j["token"]; assert j["label"]=="Checked by AI against its sources"
print("2 ok: signed off -> released:", [s["title"] for s in j["sections"]])
assert c.get(f"/api/patient/explanations/{tok}").get_json()["state"]=="ai_checked"
pdf = c.get(f"/api/patient/explanations/{tok}/handout.pdf"); assert pdf.status_code==200 and pdf.data[:4]==b"%PDF"
print("   handout pdf ok", len(pdf.data))

# 3. verifier flags a risk bullet -> whole risks section held, case goes to queue
VERIFIER["text"] = '{"results":[{"id":1,"verdict":"supported","reason":"ok"},{"id":2,"verdict":"partial","reason":"adds detail"},{"id":3,"verdict":"supported","reason":"ok"},{"id":4,"verdict":"supported","reason":"ok"}]}'
j = ask().get_json(); titles = {s["title"]:s for s in j["sections"]}
assert j["state"]=="partly_held", j
assert "Possible risks" in titles and titles["Possible risks"]["items"]==[] and titles["Possible risks"]["held"]==2, titles
print("3 ok: partial risk bullet -> risks section held; visible:", [t for t,s in titles.items() if s["items"]])
tok3=j["token"]
lst = c.get("/api/explanations").get_json()
q = [e for e in lst if e["needs_review"] and e["held_count"]==2]; assert len(q)==1, lst
assert len([e for e in lst if e["needs_review"]])==2   # + the unsigned case from step 1
full = c.get(f"/api/explanations/{q[0]['id']}").get_json()
assert any(f["kind"]=="verifier" for f in full["flags"]), full["flags"]
print("   clinician queue ok; flags:", [(f['kind']) for f in full['flags']])
assert c.get(f"/api/patient/explanations/{tok3}/handout.pdf").status_code==409

# 4. clinician approves -> patient sees everything, handout allowed
a = c.post(f"/api/explanations/{q[0]['id']}/approve", json={"reviewer":"Dr Test"}); assert a.status_code==200
j = c.get(f"/api/patient/explanations/{tok3}").get_json(); assert j["state"]=="clinician_approved"
assert any(s["title"]=="Possible risks" and s["items"] for s in j["sections"])
assert c.get(f"/api/patient/explanations/{tok3}/handout.pdf").status_code==200
print("4 ok: clinician approval releases the held case")

# 5. verifier down -> fail closed
VERIFIER["text"] = "not json at all"
j = ask().get_json(); assert j["state"]=="waiting" and j["sections"]==[], j
print("5 ok: unreadable verifier answer -> nothing released")
def boom(): raise RuntimeError("503 down")
VERIFIER["text"] = boom
import verifier as V; V.RETRIES=0
j = ask().get_json(); assert j["state"]=="waiting", j
print("   verifier exception -> nothing released")

# 6. verifier skips a claim -> unverified -> held
VERIFIER["text"] = '{"results":[{"id":1,"verdict":"supported","reason":"ok"}]}'
j = ask().get_json(); assert j["state"]=="partly_held", j
print("6 ok: skipped claims are held")

# 7. clinician rejects an auto-released case -> withdrawn
VERIFIER["text"] = all_ok
j = ask().get_json(); assert j["state"]=="ai_checked"
cid = [e for e in c.get("/api/explanations").get_json() if e["status"]=="auto_released"][0]["id"]
assert c.post(f"/api/explanations/{cid}/reject", json={"reviewer":"Dr T","note":"wrong"}).status_code==200
assert c.get(f"/api/patient/explanations/{j['token']}").get_json()["state"]=="withdrawn"
print("7 ok: reject withdraws a released case")

# 8. edit of a released case withdraws it until approved
j = ask().get_json(); cid = [e for e in c.get("/api/explanations").get_json() if e["status"]=="auto_released"][0]["id"]
full = c.get(f"/api/explanations/{cid}").get_json()
assert c.put(f"/api/explanations/{cid}", json={"sections":full["sections"]}).status_code==200
assert c.get(f"/api/patient/explanations/{j['token']}").get_json()["state"]=="waiting"
print("8 ok: edited case hidden from patient until approved")

# 9. clinician-created case is not reachable by patient endpoints; bad token 404
assert c.get("/api/patient/explanations/nope").status_code==404
print("9 ok: unknown token 404")

# 10. stale sign-off when sources change
kb.collection.docs.append("New source text added later.")
assert c.get("/api/procedures").get_json()[0]["signoff"]["state"]=="stale"
j = ask().get_json(); assert j["state"]=="waiting"
print("10 ok: changed sources invalidate sign-off")

# 11. audit trail
print("11 audit:", [x["event"] for x in c.get(f"/api/explanations/{cid}/audit").get_json()])

# 12. rate limit
app.PATIENT_LIMIT_PER_HOUR = 2; app._hits.clear()
codes=[ask().status_code for _ in range(3)]; assert codes==[201,201,429], codes
print("12 ok: rate limit", codes)
# 13. delete cases
ids=[e["id"] for e in c.get("/api/explanations").get_json()][:3]
r=c.post("/api/explanations/delete", json={"ids":ids}); assert r.get_json()["deleted"]==3, r.get_json()
assert all(c.get(f"/api/explanations/{i}").status_code==404 for i in ids)
assert c.post("/api/explanations/delete", json={"ids":"x"}).status_code==400
left=c.get("/api/explanations").get_json()[0]["id"]; assert c.delete(f"/api/explanations/{left}").get_json()["deleted"]==1
assert c.get(f"/api/explanations/{left}/audit").get_json()==[]
print("13 ok: delete")
# 14. impact numbers
imp=c.get("/api/impact").get_json(); print("14 impact:", json.dumps(imp)[:400])
assert imp["cases"]["total"]>=1 and imp["cases"]["released_auto"]+imp["cases"]["sent_to_clinician"]==imp["cases"]["total"]
assert imp["statements"]["total"]>0 and imp["by_procedure"][0]["cases"]>=1
print("ALL PASSED")
