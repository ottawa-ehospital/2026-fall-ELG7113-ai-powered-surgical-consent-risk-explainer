"""
Add a new procedure to the knowledge base with one command.

  python ingest.py list
  python ingest.py auto "Appendectomy" ["appendicitis"]    # finds the sources by itself (MedlinePlus)
  python ingest.py bulk surgeries.txt                      # one line per surgery: Name | search term
  python ingest.py medlineplus <id> "<Display name>" "<search term>"   # official MedlinePlus web service
  python ingest.py url <id> "<Display name>" <url> [<url> ...]          # public pages you choose
  python ingest.py file <id> "<Display name>" <file.txt> [<file.txt>]  # pages you saved by hand

Then (the commands print this reminder too):
  python kb_retrieval.py build        # index the new text
  # a clinician signs off the new sources once, in the dashboard ("Source sign-off")

<id> is a short folder name with letters, numbers and underscores, e.g. appendectomy.

Where the text can come from
  * MedlinePlus (US National Library of Medicine) has a free, documented web service and asks only
    that you credit MedlinePlus.gov. Its health-topic summaries describe the CONDITION, so they are
    short and may not list surgical risks. Use them next to a procedure-specific page.
  * `url` downloads ordinary web pages. Many sites (Mayo Clinic included) do not allow automated
    copying and have no public API: check the site's terms first, and prefer `file` for those.
Pip: pip install requests beautifulsoup4
"""
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

import procedures

KB_DIR = Path("kb")
MEDLINE = "https://wsearch.nlm.nih.gov/ws/query"
MIN_WORDS = 400
RISK_WORDS = re.compile(r"\brisks?\b|complication", re.I)


def slug(text):
    return re.sub(r"[^a-z0-9]+", "_", text.lower()).strip("_")[:40] or "source"


def html_to_text(html):
    """Plain text from an HTML snippet or page (scripts, menus and footers removed)."""
    from bs4 import BeautifulSoup
    soup = BeautifulSoup(html, "html.parser")
    for tag in soup(["script", "style", "nav", "header", "footer", "aside", "form", "noscript"]):
        tag.decompose()
    root = soup.find("main") or soup.find("article") or soup.body or soup
    lines = []
    for el in root.find_all(["h1", "h2", "h3", "h4", "p", "li"]):
        t = " ".join(el.get_text(" ", strip=True).split())
        if t:
            lines.append(t)
    if not lines:                       # a snippet with no <p>/<li> tags
        return " ".join(root.get_text(" ", strip=True).split())
    return "\n".join(lines)


def parse_medlineplus(xml_text, max_topics=3):
    """The web service answers with XML. Returns [(title, url, text)] for the best matches."""
    root = ET.fromstring(xml_text)
    out = []
    for doc in root.iter("document"):
        fields = {c.get("name"): (c.text or "") for c in doc.findall("content")}
        full = fields.get("FullSummary") or fields.get("fullSummary") or ""
        from bs4 import BeautifulSoup
        title = BeautifulSoup(fields.get("title", ""), "html.parser").get_text(" ", strip=True) or "MedlinePlus topic"
        text = html_to_text(f"<body>{full}</body>")
        if text:
            out.append((title, doc.get("url", ""), text))
        if len(out) >= max_topics:
            break
    return out


def save(proc_id, name, items):
    """items = [(source_label, text)]. Writes kb/<id>/<slug>.txt with the source on line 1."""
    folder = KB_DIR / proc_id
    folder.mkdir(parents=True, exist_ok=True)
    total, risky = 0, False
    for label, text in items:
        (folder / f"{slug(label)}.txt").write_text(f"{label}\n{text}\n", encoding="utf-8")
        total += len(text.split())
        risky = risky or bool(RISK_WORDS.search(text))
        print(f"  saved {slug(label)}.txt ({len(text.split())} words)")
    procedures.register(proc_id, name)
    print(f"\n{name}: {total} words from {len(items)} source(s).")
    if total < MIN_WORDS:
        print(f"  WARNING: under {MIN_WORDS} words. The explanation will be thin; add another source.")
    if not risky:
        print("  WARNING: no passage mentions 'risk' or 'complication'. Add a source that lists risks, "
              "or every explanation for this procedure will be held for a clinician.")
    print("\nNext: python kb_retrieval.py build   then have a clinician sign off the sources.")


def cmd_medlineplus(proc_id, name, term):
    import requests
    r = requests.get(MEDLINE, params={"db": "healthTopics", "term": term, "retmax": 5,
                                      "rettype": "topic", "tool": "consent_explainer_course"},
                     timeout=30)
    r.raise_for_status()
    topics = parse_medlineplus(r.text)
    if not topics:
        sys.exit(f"MedlinePlus returned nothing for '{term}'. Try another search term.")
    print("MedlinePlus topics found:", "; ".join(t[0] for t in topics))
    save(proc_id, name, [(f"MedlinePlus (NLM): {t} - {u}", x) for t, u, x in topics])


def fetch_medlineplus(term):
    import requests
    for rettype in ("topic", "all"):
        r = requests.get(MEDLINE, params={"db": "healthTopics", "term": term, "retmax": 5,
                                          "rettype": rettype, "tool": "consent_explainer_course"},
                         timeout=30)
        r.raise_for_status()
        topics = parse_medlineplus(r.text)
        if topics:
            return topics
    return []


GENERIC = {"surgery", "and", "of", "the", "for", "disorders", "injuries", "disease", "diseases"}


def relevant(title, term):
    """A topic is kept only if its title contains every meaningful word of the search term."""
    words = [w for w in re.findall(r"[a-z]+", term.lower()) if w not in GENERIC] or \
            re.findall(r"[a-z]+", term.lower())
    t = title.lower()
    return all(w in t for w in words)


def auto_one(name, term=None):
    """Add one surgery. `term` is what to search MedlinePlus for (default: the name).
    Returns (id, words, has_risk_text) or None."""
    term = term or name
    proc_id = slug(name)
    topics = fetch_medlineplus(term)
    if not topics:
        print(f"  {name}: MedlinePlus has nothing for '{term}'. Try another search term, or use 'file'.")
        return None
    keep = [t for t in topics if relevant(t[0], term)]
    dropped = [t[0] for t in topics if t not in keep]
    if dropped:
        print(f"  {name}: left out unrelated topics: {', '.join(dropped)}")
    if not keep:
        keep = topics[:1]
        print(f"  {name}: no topic title matches '{term}'. Kept only '{keep[0][0]}'. CHECK IT, or change the search term.")
    topics = keep
    folder = KB_DIR / proc_id
    if folder.is_dir():                       # replace what an earlier run saved
        for old in folder.glob("medlineplus_*.txt"):
            old.unlink()
    items = [(f"MedlinePlus (NLM): {t} - {u}", x) for t, u, x in topics]
    save(proc_id, name, items)
    text = " ".join(x for _, x in items)
    return proc_id, len(text.split()), bool(RISK_WORDS.search(text))


def cmd_bulk(path):
    import time
    names = []
    for l in Path(path).read_text(encoding="utf-8").splitlines():
        if l.strip():
            parts = [p.strip() for p in l.split("|")]
            names.append((parts[0], parts[1] if len(parts) > 1 and parts[1] else None))
    rows = []
    for n, term in names:
        rows.append((n, auto_one(n, term)))
        time.sleep(1)          # the service allows 85 requests a minute; we stay far below
    print("\nSUMMARY")
    for n, r in rows:
        print(f"  {n:35} " + ("NOT FOUND" if r is None else
              f"{r[1]} words, " + ("mentions risks" if r[2] else "NO risk text: cases will be held for a clinician")))
    print("\nNext: python kb_retrieval.py build   then 'Source sign-off' in the dashboard.")


def cmd_url(proc_id, name, urls):
    import requests
    items = []
    for u in urls:
        r = requests.get(u, headers={"User-Agent": "consent-explainer-course-project"}, timeout=30)
        r.raise_for_status()
        text = html_to_text(r.text)
        if len(text.split()) < 100:
            print(f"  skipped {u}: almost no text (the page may need a browser or may block scripts)")
            continue
        title = ""
        m = re.search(r"<title>(.*?)</title>", r.text, re.S | re.I)
        if m:
            title = " ".join(m.group(1).split())
        items.append((f"{title or slug(u)} - {u}", text))
    if not items:
        sys.exit("No usable pages. Save the pages by hand and use the 'file' command instead.")
    save(proc_id, name, items)


def cmd_file(proc_id, name, files):
    items = []
    for f in files:
        lines = Path(f).read_text(encoding="utf-8").splitlines()
        if len(lines) < 2:
            sys.exit(f"{f}: first line must be the source name or URL, the rest the text.")
        items.append((lines[0].strip(), "\n".join(lines[1:])))
    save(proc_id, name, items)


def main(argv):
    if len(argv) < 2:
        return print(__doc__)
    cmd = argv[1]
    if cmd == "list":
        for k, v in procedures.load().items():
            n = len(list((KB_DIR / k).glob("*.txt"))) if (KB_DIR / k).is_dir() else 0
            print(f"{k:28} {n} source file(s)  {v}")
        return
    if cmd == "auto" and len(argv) >= 3:
        return auto_one(argv[2], argv[3] if len(argv) > 3 else None)
    if cmd == "bulk" and len(argv) >= 3:
        return cmd_bulk(argv[2])
    if len(argv) < 5 or not re.fullmatch(r"[a-z0-9_]+", argv[2]):
        return print(__doc__)
    proc_id, name = argv[2], argv[3]
    {"medlineplus": lambda: cmd_medlineplus(proc_id, name, argv[4]),
     "url": lambda: cmd_url(proc_id, name, argv[4:]),
     "file": lambda: cmd_file(proc_id, name, argv[4:])}.get(cmd, lambda: print(__doc__))()


if __name__ == "__main__":
    main(sys.argv)
