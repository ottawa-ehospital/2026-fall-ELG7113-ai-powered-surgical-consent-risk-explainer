# AI-Powered Surgical Consent & Risk Explainer

Robotic Surgery course project (Fall 2026), Seyedehsan Mousavi, Carleton University.

A patient-facing system that explains a surgery in plain language, using only numbered passages of public
patient-education sources. Every statement is cited and checked twice (program checks + a second AI model).
A case reaches the patient only if every statement passes and a clinician has signed off the surgery's sources.
Anything doubtful, or any failure of the checker, is held for a clinician. **Prototype for coursework. Not for
real patients. Synthetic patients only.**

## Stack
Python / Flask API, Chroma vector index, Groq-hosted models (writer: `openai/gpt-oss-20b`, verifier: a second model),
SQLite, Flutter Web (clinician dashboard + patient page).

## Folders and files
| Path | What it does |
|---|---|
| `app.py` | Flask API: cases, patient endpoints, sign-off, audit log, Impact numbers |
| `generate_explanation.py` | Retrieval + writer prompt + post-processing |
| `checks.py` | Program checks (citations, word overlap, sex wording, reading grade) |
| `verifier.py` | Second-model verifier and triage (fail closed) |
| `ingest.py`, `procedures.py`, `surgeries.txt` | Bulk import of surgeries from MedlinePlus; procedure list |
| `kb_retrieval.py` | Builds and queries the Chroma index (`python kb_retrieval.py build`) |
| `handout.py` | PDF handout |
| `evaluate.py`, `eval_verifier.py` | Evaluation scripts (12 synthetic cases; bullet sampling; verifier test) |
| `test_flow.py` | 14 automated safety-flow tests with fake models (no API key needed) |
| `kb/` | Source texts per procedure |
| `dashboard/` | Flutter Web app |

## Run it (Windows PowerShell)
```powershell
pip install flask chromadb groq beautifulsoup4 requests
$env:GROQ_API_KEY = "your-key"        # never commit the key
python kb_retrieval.py build          # index the kb/ folder
python app.py                         # API on http://127.0.0.1:5001
cd dashboard
flutter run -d chrome
```
Add more surgeries: edit `surgeries.txt` (lines `Name | search term`), run `python ingest.py bulk surgeries.txt`,
delete `chroma_store`, rebuild the index, then approve the sources in the dashboard ("Approve sources").

## Tests
```powershell
$env:BACKEND_DIR = "."
python test_flow.py                   # expect: ALL PASSED
```

## Evaluation (summary)
12 synthetic patients, 467 bullets, 380 factual bullets: all cited. Reading grade 7.9 (sources 9.9).
100-bullet samples (AI-assisted grades): v1 90/7/3, v2 94/6/0, v3 91/9/0 (supported/partly/unsupported).
Hand validation and a clinician study are future work. See the report for limitations.

## Credits
Patient information courtesy of MedlinePlus.gov, National Library of Medicine. Other sources are credited in the report.
