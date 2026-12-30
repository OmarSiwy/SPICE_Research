#!/usr/bin/env python3
"""Whole runs two ways, one thread, nothing folded: whole.py <out.tsv> <programs A>[,NAME=value]... <programs B>[,NAME=value]... <deck>...
A row a deck: status, points and instructions of either, B over A, and the farthest that a watched value lies apart at a time both have. Decks as in pairs.py;
a .txt is vs-driver's, which folds nothing."""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

PERF = "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf"
LIMIT = float(os.environ.get("LIMIT", "280"))


def run(arm, deck):
    programs, *switches = arm.split(",")
    with tempfile.TemporaryDirectory() as room:
        out, count = os.path.join(room, "out"), os.path.join(room, "count")
        command = [f"{programs}/bin/vs-driver", os.path.abspath(deck), out, "workers=1", "repeats=1"]
        try:
            subprocess.run([PERF, "stat", "-x,", "-e", "instructions:u", "-o", count, *command], cwd=room, env={**os.environ, **dict(word.split("=", 1) for word in switches)}, capture_output=True, timeout=LIMIT)
        except subprocess.TimeoutExpired:
            return {"status": "over the limit"}
        if not os.path.exists(out):
            return {"status": "none"}
        text = open(out).read()
        counted = re.search(r"^(\d+),", open(count).read(), re.M)
        steps = re.search(r"^steps accepted (\d+) rejected (\d+) iterations (\d+)", text, re.M)
        rows = [[float(v) for v in line.split()[1:]] for line in text.splitlines() if line.startswith("row")]
        return {"status": re.search(r"^status (\S+)", text, re.M)[1], "instructions": int(counted[1]), "steps": " ".join(steps.groups()), "rows": rows}


def pair(deck):
    a, b = (run(arm, deck) for arm in arms)
    row = ["/".join(deck.split("/")[-2:]), a["status"], a.get("steps", ""), a.get("instructions", ""), b["status"], b.get("steps", ""), b.get("instructions", "")]
    if "rows" not in a or "rows" not in b:
        return row
    row.append(f"{b['instructions'] / a['instructions']:.4f}")
    if [r[0] for r in a["rows"]] != [r[0] for r in b["rows"]]:
        return [*row, "another grid"]
    return [*row, f"{max((abs(p - q) for r, s in zip(a['rows'], b['rows']) for p, q in zip(r[1:], s[1:])), default=0):.2e}"]


if __name__ == "__main__":
    out, *arms = sys.argv[1:4]
    with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("AT_ONCE", "6"))) as crew, open(out, "w") as file:
        print(*"deck status_a steps_a instructions_a status_b steps_b instructions_b ratio apart".split(), sep="\t", file=file)
        for row in crew.map(pair, sys.argv[4:]):
            print(*row, sep="\t", file=file, flush=True)
