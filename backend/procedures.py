"""
The list of procedures the system knows about (id -> display name).

It lives in kb/procedures.json so that `ingest.py` can add a procedure and the web API
picks it up without editing any Python. The id is also the folder name under kb/.
"""
import json
from pathlib import Path

KB_DIR = Path("kb")
REGISTRY = KB_DIR / "procedures.json"

DEFAULT = {
    "lap_cholecystectomy": "Laparoscopic cholecystectomy (gallbladder removal)",
    "robotic_prostatectomy": "Robotic radical prostatectomy",
    "inguinal_hernia_repair": "Inguinal hernia repair",
}


def load():
    """Return {id: name}. Folders under kb/ that are not listed yet get a readable name."""
    procs = {}
    if REGISTRY.exists():
        try:
            procs = json.loads(REGISTRY.read_text(encoding="utf-8"))
        except (ValueError, OSError):
            procs = {}
    if not procs:
        procs = dict(DEFAULT)
    if KB_DIR.is_dir():
        for d in sorted(p for p in KB_DIR.iterdir() if p.is_dir()):
            procs.setdefault(d.name, d.name.replace("_", " ").capitalize())
    return procs


def register(proc_id, name):
    """Add or rename a procedure and save the list."""
    KB_DIR.mkdir(exist_ok=True)
    procs = load()
    procs[proc_id] = name
    REGISTRY.write_text(json.dumps(procs, indent=2), encoding="utf-8")
    return procs
