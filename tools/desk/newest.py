#!/usr/bin/env python3
"""After a merge: of two lines of the research log on one subject, and of two rows of ideas.tsv with one id, the one of the branch just merged stays.
The files merge by union, so a line that a branch has changed stands there twice. Usage: newest.py, in a worktree whose HEAD is the merge."""
import subprocess, sys
taken = 0
for path, key in (("docs/research/16-log.md", lambda l: l.split("|")[1].strip()[:60] if l.startswith("|") and l.count("|") > 2 else None),
                  ("docs/research/ideas.tsv", lambda l: l.split("\t")[0])):
    theirs = set(subprocess.run(["git", "show", f"HEAD^2:{path}"], capture_output=True, text=True, check=True).stdout.splitlines())
    lines, rows = open(path).read().splitlines(), {}
    for at, line in enumerate(lines):
        if key(line): rows.setdefault(key(line), []).append(at)
    old = {at for ats in rows.values() if len(ats) > 1 and any(lines[a] in theirs for a in ats) for at in ats if lines[at] not in theirs}
    for at in sorted(old): print(f"{path}:{at + 1} goes: {lines[at][:100]}")
    if old: open(path, "w").write("\n".join(l for at, l in enumerate(lines) if at not in old) + "\n")
    taken += len(old)
sys.exit(0 if taken else 1)
