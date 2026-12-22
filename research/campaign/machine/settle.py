#!/usr/bin/env python3
"""Writes this batch's decisions into the ledger: settle.py [--check]. Reads settle.tsv (ideas about the machine), decide.tsv
(ideas that change no run time) and ideas_new.md (verdicts of this batch's own ideas); changes docs/research/ideas.tsv,
paths.tsv and verdicts/. Running it twice changes nothing: a verdict that has this batch's line is left alone."""
import csv, glob, os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__)); DOCS = os.path.normpath(os.path.join(HERE, "../../../docs/research"))
MARK = "**2026-12-22, campaign (machine).**"; REPORT = "[report](../../../research/campaign/machine/REPORT.md)"
read = lambda p: open(p, encoding="utf-8").read()
table = lambda p: list(csv.DictReader(open(p, encoding="utf-8"), delimiter="\t", quoting=csv.QUOTE_NONE))
def slug(head):
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", head).lower()
    return re.sub(r"[^\w\- ]", "", text).strip().replace(" ", "-")

items = {}
for r in table(f"{HERE}/settle.tsv"): items[r["id"]] = r
for r in table(f"{HERE}/decide.tsv"):
    closed = r["status"].startswith("closed")
    items[r["id"]] = {"outcome": {"owner": "not now"}.get(r["decision"], r["decision"]), "status": r["status"], "best": "", "cpu": "changes no cost" if closed else "", "card": "changes no cost" if closed else "", "note": r["reason"]}
WORD = {"take": "TAKEN", "discard": "DISCARDED"}; SAY = {"take": "Take.", "discard": "Discard.", "not now": "Not now."}

moved = {}                                                   # old anchor -> new, by verdict file
found = set()
for path in sorted(glob.glob(f"{DOCS}/verdicts/*.md")):
    parts = re.split(r"(?m)^(?=### )", read(path))
    for k, part in enumerate(parts):
        head = re.match(r"### (.*)", part)
        if not head or ": pointer to " in head[1]: continue
        r = items.get(head[1].split()[0].rstrip(":"))
        if not r: continue
        name = head[1].split()[0].rstrip(":"); found.add(name)
        if MARK in part: continue
        title = head[1]
        if r["outcome"] in WORD: title = re.sub(r": (TAKEN|DISCARDED|OPEN)\b.*$", ": " + WORD[r["outcome"]], title)
        if title != head[1]: moved[(os.path.basename(path), slug(head[1]))] = slug(title)
        said = " ".join(x for x in (r["best"] and r["best"][0].upper() + r["best"][1:] + ".", r["note"], r["cpu"] not in ("", "changes no cost") and f"Processor: {r['cpu']}.", r["card"] not in ("", "changes no cost") and f"Card: {r['card']}.") if x)
        tail = re.search(r"\s*((?:<a [^\n]*\n|---\s*|## [^\n]*\n[\s\S]*)?)$", part)
        body = part.replace(head[0], "### " + title, 1).rstrip("\n")
        cut = re.search(r"(?m)^## ", body)                    # a new chapter may follow the last verdict of one
        line = f"\n\n{MARK} {SAY[r['outcome']]} {said} {REPORT}\n"
        parts[k] = body + line + "\n" if not cut else body[:cut.start()].rstrip("\n") + line + "\n" + body[cut.start():] + "\n\n"
    text = "".join(parts).rstrip("\n") + "\n"
    if "--check" not in sys.argv and text != read(path): open(path, "w", encoding="utf-8").write(text)
missing = set(items) - found
if missing: print("no verdict for", sorted(missing))

# Anchors that changed with their headings.
for path in [p for p in glob.glob(f"{DOCS}/**/*", recursive=True) if p.endswith((".md", ".tsv")) and "/sources/" not in p]:
    text = old = read(path)
    for (file, a), b in moved.items():
        text = re.sub(re.escape(file) + "#" + re.escape(a) + r"(?![\w-])", f"{file}#{b}", text)
        if os.path.basename(path) == file: text = re.sub(r"\(#" + re.escape(a) + r"\)", f"(#{b})", text)
    if text != old and "--check" not in sys.argv: open(path, "w", encoding="utf-8").write(text)

def repair():
    """A link to a verdict whose heading has since changed its last word (TAKEN, DISCARDED, OPEN) finds it again."""
    now = {}
    for p in glob.glob(f"{DOCS}/verdicts/*.md"):
        now[os.path.basename(p)] = {re.sub(r"-(taken|discarded|open)(-re-judge)?(-.*)?$", "", slug(h)): slug(h) for h in re.findall(r"(?m)^### (.*)$", read(p))}
    for path in [p for p in glob.glob(f"{DOCS}/**/*", recursive=True) if p.endswith((".md", ".tsv")) and "/sources/" not in p]:
        def fix(m):
            at = now.get(m[1] or os.path.basename(path), {}); a = m[2]
            return m[0] if a in at.values() else (m[1] or "") + "#" + at.get(re.sub(r"-(taken|discarded|open)(-re-judge)?(-.*)?$", "", a), a)
        text = read(path); new = re.sub(r"(\w[\w-]*\.md)?#([^)\s]+)", fix, text)
        if new != text and "--check" not in sys.argv: open(path, "w", encoding="utf-8").write(new)
def rewrite(name, change):
    lines = read(f"{DOCS}/{name}").split("\n"); head = lines[0].split("\t")
    rows = [dict(zip(head, l.split("\t"))) for l in lines[1:] if l]
    rows = change(rows, head)
    if "--check" not in sys.argv: open(f"{DOCS}/{name}", "w", encoding="utf-8").write("\n".join(["\t".join(head)] + ["\t".join(r[h] for h in head) for r in rows]) + "\n")
def ideas(rows, head):
    for r in rows:
        i = items.get(r["id"])
        if not i: continue
        r["status"] = i["status"] or r["status"]
        if i["best"]: r["best_number"] = i["best"]
    return rows
def paths(rows, head):
    have = {r["id"]: r for r in rows}
    for name, i in items.items():
        if i["status"].startswith("closed"): have[name] = {"id": name, "cpu": i["cpu"], "card": i["card"]}
        elif name in have and i["outcome"] != "discard" and have[name]["cpu"] != "changes no cost": del have[name]
    return sorted(have.values(), key=lambda r: order.get(r["id"], 1e9))
order = {l.split("\t")[0]: k for k, l in enumerate(read(f"{DOCS}/ideas.tsv").split("\n"))}
rewrite("ideas.tsv", ideas); rewrite("paths.tsv", paths)
repair()
