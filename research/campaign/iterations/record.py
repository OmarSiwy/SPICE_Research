#!/usr/bin/env python3
"""Writes this batch's results into the knowledge base: row, verdict (heading, dated line, links to it) and paths.
`record.py` applies verdicts.json, which is the record; running it twice changes nothing."""
import json
import os
import re
import subprocess

HERE = os.path.dirname(os.path.abspath(__file__))
KB = os.path.join(HERE, "..", "..", "..", "docs", "research")
REPORT = "[report](../../../research/campaign/iterations/REPORT.md)"


def anchor(heading):
    text = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", heading).replace("`", "").lower()
    return re.sub(r"[^\w\- ]", "", text).replace(" ", "-")


entries = json.load(open(os.path.join(HERE, "verdicts.json")))
rows = open(f"{KB}/ideas.tsv", encoding="utf-8").read().split("\n")
paths = open(f"{KB}/paths.tsv", encoding="utf-8").read().rstrip("\n").split("\n")
documents = subprocess.run(["git", "-C", KB, "ls-files", "*.md", "*.tsv", "../*.md"], capture_output=True, text=True).stdout.split()
for id, e in entries.items():
    at = next(k for k, r in enumerate(rows) if r.split("\t")[0] == id)
    cells = rows[at].split("\t")
    cells[4] = e["status"]
    cells[7] = e["best"]
    cells[8] = e["reopen"]
    rows[at] = "\t".join(cells)
    if "cpu" in e:
        line = f"{id}\t{e['cpu']}\t{e['card']}"
        known = [k for k, p in enumerate(paths) if p.split("\t")[0] == id]
        if known:
            paths[known[0]] = line
        else:
            paths.append(line)
    else:
        paths = [p for p in paths if p.split("\t")[0] != id]
    for name in documents:
        if not name.startswith("verdicts/"):
            continue
        path = os.path.join(KB, name)
        text = open(path, encoding="utf-8").read()
        found = re.search(rf"^### {re.escape(id)} (?!.*: pointer to )(.*): (TAKEN|DISCARDED|OPEN)([^\n]*)$", text, re.M)
        if not found:
            continue
        old = found[0]
        new = f"### {id} {found[1]}: {e['verdict']}"
        text = text.replace(old, new, 1)
        dated = f"**2026-12-22, campaign.** {e['text']} {REPORT}."
        start = text.index(new) + len(new)
        end = text.find("\n### ", start)
        end = len(text) if end < 0 else end
        section = re.sub(r"\n\n\*\*2026-12-22, campaign\.\*\*[^\n]*iterations/REPORT\.md\)\.", "", text[start:end])
        text = text[:start] + "\n\n" + dated + ("\n\n" + section.lstrip("\n") if section.strip() else "\n") + text[end:]
        open(path, "w", encoding="utf-8").write(text)
        before, after = anchor(old[4:]), anchor(new[4:])
        if before != after:
            for other in documents:
                full = os.path.join(KB, other)
                if not os.path.exists(full) or other in ("ideas.tsv", "paths.tsv"):
                    continue
                body = open(full, encoding="utf-8").read()
                if "#" + before in body:
                    open(full, "w", encoding="utf-8").write(re.sub(re.escape("#" + before) + r"(?![\w-])", "#" + after, body))
            rows = [re.sub(re.escape("#" + before) + r"(?![\w-])", "#" + after, r) for r in rows]
        break
    else:
        print("no verdict heading for", id)
open(f"{KB}/ideas.tsv", "w", encoding="utf-8").write("\n".join(rows))
open(f"{KB}/paths.tsv", "w", encoding="utf-8").write("\n".join(paths) + "\n")
