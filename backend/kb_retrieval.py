"""
Step 1: build the knowledge base index and test retrieval (no LLM yet).

Folder layout:
  kb/
    lap_cholecystectomy/
      sages_guideline.txt     <- first line = source name / URL, rest = text
      nhs_patient_info.txt
    robotic_prostatectomy/
      ...
    inguinal_hernia_repair/
      ...

Setup:
  pip install chromadb

Run:
  python kb_retrieval.py build
  python kb_retrieval.py query "infection risk" lap_cholecystectomy
"""
import sys
from pathlib import Path

import chromadb

KB_DIR = Path("kb")
DB_DIR = "chroma_store"
CHUNK_WORDS = 250
OVERLAP_WORDS = 50

client = chromadb.PersistentClient(path=DB_DIR)
collection = client.get_or_create_collection("surgical_kb")


def chunk_text(text, size=CHUNK_WORDS, overlap=OVERLAP_WORDS):
    words = text.split()
    step = size - overlap
    return [" ".join(words[i:i + size]) for i in range(0, max(len(words), 1), step)]


def build():
    ids, docs, metas = [], [], []
    for proc_dir in sorted(p for p in KB_DIR.iterdir() if p.is_dir()):
        for f in sorted(proc_dir.glob("*.txt")):
            lines = f.read_text(encoding="utf-8").splitlines()
            source = lines[0].strip() if lines else f.name
            body = "\n".join(lines[1:])
            for n, chunk in enumerate(chunk_text(body)):
                if not chunk.strip():
                    continue
                ids.append(f"{proc_dir.name}:{f.stem}:{n}")
                docs.append(chunk)
                metas.append({"procedure": proc_dir.name, "source": source, "file": f.name})
    if not ids:
        print("No text found. Add .txt files under kb/<procedure>/ first.")
        return
    collection.upsert(ids=ids, documents=docs, metadatas=metas)
    print(f"Indexed {len(ids)} chunks.")


def query(text, procedure=None, k=4):
    where = {"procedure": procedure} if procedure else None
    res = collection.query(query_texts=[text], n_results=k, where=where)
    for doc, meta, dist in zip(res["documents"][0], res["metadatas"][0], res["distances"][0]):
        print(f"\n--- {meta['procedure']} | {meta['source']} | distance {dist:.3f}")
        print(doc[:500] + ("..." if len(doc) > 500 else ""))


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
    elif sys.argv[1] == "build":
        build()
    elif sys.argv[1] == "query":
        query(sys.argv[2], sys.argv[3] if len(sys.argv) > 3 else None)
