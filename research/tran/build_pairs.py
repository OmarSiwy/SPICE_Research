#!/usr/bin/env python3
"""Whole builds by the judge of research/kinds (KILL.md, 9): build_pairs.py <today.jsonl: arms B and C> <name>=<runs of arm C by another build>... [circuits]
Each build's error over today's replay (C) and over none (B), in pairs at 60 settings, and its iterations over C's."""
import json
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "kinds"))
import judge  # noqa: E402

given = [word.split("=", 1) for word in sys.argv[2:] if "=" in word]
rows = [json.loads(line) for line in open(sys.argv[1])]
for name, path in given:
    rows += [{**json.loads(line), "arm": name} for line in open(path)]
whole = set.intersection(*({row["circuit"] for row in rows if row["arm"] == arm} for arm in {row["arm"] for row in rows}))
judge.RATIOS = [(f"{name} over {what}", name, arm) for name, _ in given for arm, what in (("C", "today's replay"), ("B", "no replay"))]
with tempfile.NamedTemporaryFile("w", suffix=".jsonl") as file:
    file.write("".join(json.dumps(row) + "\n" for row in rows if row["circuit"] in whole))
    file.flush()
    sys.argv = [sys.argv[0], file.name] + (["circuits"] if "circuits" in sys.argv else [])
    judge.main()
count = lambda arm: {c: sum(r["counts"][2] for r in rows if r["arm"] == arm and r["circuit"] == c and "counts" in r) for c in whole}  # noqa: E731
base = count("C")
for name, _ in given:
    own = count(name)
    ratios = sorted((own[c] / base[c], c) for c in whole if base[c] and own[c])
    print(f"iterations, {name} over C: least {ratios[0]}, most {ratios[-1]}, middle {ratios[len(ratios) // 2][0]:.4f}, {len(ratios)} circuits")
