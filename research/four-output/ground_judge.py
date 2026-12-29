#!/usr/bin/env python3
"""The error of the trial of lines D and E on the circuits of research/kinds, by its judge: ground_judge.py <runs of arms B,C with no knob> <runs of arm C with FOUR_GROUND and FOUR_CERTIFY> [<the same with FOUR_CURVE>] [circuits]

Runs: `ARMS=B,C arms.py errors <out>` and `ARMS=C arms.py errors <out>` with $DRIVER a script that sets the knobs and calls `vs-driver` of `trial.patch`. The trial's arm C is called G here, that with the parabola P.
Behind the ratios of the errors the iterations of G and P over those of C, by kind, and who failed where C did not."""
import collections
import json
import math
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "kinds"))
import judge  # noqa: E402

files = [word for word in sys.argv[1:] if word != "circuits"]
rows = [json.loads(line) for line in open(files[0])]
for path, name in zip(files[1:], "GP"):
    rows += [{**json.loads(line), "arm": name} for line in open(path)]
whole = set.intersection(*({row["circuit"] for row in rows if row["arm"] == arm} for arm in {row["arm"] for row in rows}))
with tempfile.NamedTemporaryFile("w", suffix=".jsonl", delete=False) as file:
    file.write("".join(json.dumps(row) + "\n" for row in rows if row["circuit"] in whole))
judge.RATIOS = [(f"{new} over {old}", new, old) for new, old in (("G", "C"), ("G", "B"), ("C", "B"), ("P", "C"), ("P", "G"), ("P", "B")) if new in {row["arm"] for row in rows}]
sys.argv = [sys.argv[0], file.name] + (["circuits"] if "circuits" in sys.argv else [])
judge.main()
os.unlink(file.name)
table = {row["circuit"]: row["kind"] for row in judge.csv.DictReader(open(os.path.join(HERE, "..", "kinds", "circuits.tsv")), delimiter="\t")}
sums = collections.defaultdict(list)
for row in rows:
    if "counts" in row and row["circuit"] in whole:
        sums[row["circuit"], row["arm"]].append(row["counts"][2])
for arm in "GP":
    kinds = collections.defaultdict(list)
    for (name, one), counts in sums.items():
        if one == arm and (name, "C") in sums:
            kinds[table[name]].append((sum(counts) / len(counts) / (sum(sums[name, "C"]) / len(sums[name, "C"])), name))
    if kinds:
        print(f"\niterations, {arm} over C: " + "; ".join(f"{kind} {math.exp(sum(math.log(r) for r, _ in found) / len(found)):.3f} ({min(found)[0]:.2f} {min(found)[1]} to {max(found)[0]:.2f} {max(found)[1]})" for kind, found in kinds.items()))
