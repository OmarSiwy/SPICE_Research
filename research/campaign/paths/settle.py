#!/usr/bin/env python3
"""Writes settlements into the ledger: python3 settle.py <file> ...   (safe to run again)

A file holds one block an idea, written by hand:
    == <id>
    cpu: ...        the line of paths.tsv; left out: stays as it is
    card: ...
    status: ...     of ideas.tsv; best: ..., reopen: ... the same
    head: ...       TAKEN, DISCARDED or OPEN with its rider, the end of the verdict's heading; links to it are moved
    note: ...       the dated line in the verdict; left out: made of the cpu and card lines given here
    # ...           a comment
"""
import glob
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
BASE = os.path.join(HERE, "..", "..", "..", "docs", "research")
DATE = "**2026-12-22, campaign, both paths.** "


def slug(text):
    return re.sub(r"[^\w\- ]", "", re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", text).lower()).strip().replace(" ", "-")


def table(name):
    lines = open(os.path.join(BASE, name), encoding="utf-8").read().splitlines()
    return lines[0].split("\t"), [line.split("\t") for line in lines[1:]]


def write(name, head, rows):
    open(os.path.join(BASE, name), "w", encoding="utf-8").write("\n".join("\t".join(r) for r in [head] + rows) + "\n")


def blocks(path):
    entry = None
    for line in open(path, encoding="utf-8"):
        line = line.rstrip("\n")
        if line.startswith("== "):
            if entry:
                yield entry
            entry = {"id": line[3:].strip()}
        elif line.strip() and not line.startswith("#"):
            key, value = line.split(": ", 1)
            assert key in ("cpu", "card", "status", "best", "reopen", "head", "note"), line
            assert key not in entry and "\t" not in value, line
            entry[key] = value.strip()
    if entry:
        yield entry


def main():
    entries = [e for path in sys.argv[1:] for e in blocks(path)]
    ids = [e["id"] for e in entries]
    assert len(set(ids)) == len(ids), "an idea is settled twice"
    head, ideas = table("ideas.tsv")
    paths_head, paths = table("paths.tsv")
    row, path_row = {r[0]: r for r in ideas}, {r[0]: r for r in paths}
    column = {name: head.index(name) for name in ("status", "best_number", "reopen_or_kill")}
    texts = {p: open(p, encoding="utf-8").read() for p in glob.glob(f"{BASE}/verdicts/*.md")}
    moved = {}
    for e in entries:
        i = e["id"]
        r = row[i]
        for key, name in (("status", "status"), ("best", "best_number"), ("reopen", "reopen_or_kill")):
            if key in e:
                r[column[name]] = e[key]
        if "cpu" in e or "card" in e:
            if i not in path_row:
                path_row[i] = [i, "", ""]
                paths.append(path_row[i])
            for k, key in ((1, "cpu"), (2, "card")):
                path_row[i][k] = e.get(key, path_row[i][k])
            assert path_row[i][1] and path_row[i][2], f"{i}: one path has no line"
        said = [f"On the CPU: {e['cpu']}." if "cpu" in e else "", f"On a card: {e['card']}." if "card" in e else ""]
        note = DATE + e.get("note", " ".join(s for s in said if s))
        if "priced" in note:
            note += " Arithmetic: [shares](../../../research/campaign/paths/shares.txt)."
        found = [(p, m) for p, t in texts.items() for m in re.finditer(r"(?m)^### (.*)$", t) if m[1].split()[0].rstrip(":").lower() == i.lower() and ": pointer to " not in m[1]]
        assert len(found) == 1, f"{i}: {len(found)} verdicts"
        p, m = found[0]
        old = new = m[1]
        if "head" in e:
            new = re.sub(r": (TAKEN|DISCARDED|OPEN).*$", lambda _: ": " + e["head"], old)
            if slug(new) != slug(old):
                moved[slug(old)] = slug(new)
        rest = texts[p][m.end():]
        end = re.search(r"(?m)^#{2,3} ", rest)
        body = rest[:end.start()] if end else rest
        kept = re.sub(r"\n\n" + re.escape(DATE) + r"[^\n]*", "", body)      # a second run replaces its own line
        texts[p] = texts[p][:m.start()] + "### " + new + "\n\n" + note + "\n" + "\n" + kept.lstrip("\n") + (rest[end.start():] if end else "")
    write("ideas.tsv", head, ideas)
    write("paths.tsv", paths_head, paths)
    for p, t in texts.items():
        open(p, "w", encoding="utf-8").write(t)
    if moved:
        for p in glob.glob(f"{BASE}/*.md") + glob.glob(f"{BASE}/*.tsv") + glob.glob(f"{BASE}/verdicts/*.md") + glob.glob(f"{HERE}/../*/REPORT.md"):
            t = open(p, encoding="utf-8").read()
            u = re.sub(r"#([\w\-]+)", lambda m: "#" + moved.get(m[1], m[1]), t)
            if u != t:
                open(p, "w", encoding="utf-8").write(u)
    print(f"{len(entries)} settled")


main()
