#!/usr/bin/env python3
"""Which cells of axes.toml no circuit of circuits.tsv fills: values of an axis, and pairs that change a path.
Usage: python3 -I research/coverage/cells.py [have] [made=<folder>]
`have` counts the circuits we had alone; `made=` those with a deck <folder>/<name>.txt. Exit code 1 while a cell is empty.
A cell only the holdout fills is named too: nobody may tune by it. A cell of a pair is filled by one circuit that has them all."""
import collections
import csv
import os
import sys
import tomllib

HERE = os.path.dirname(os.path.abspath(__file__))
axes = tomllib.load(open(os.path.join(HERE, "axes.toml"), "rb"))
pairs = axes.pop("pair")
words = dict(word.partition("=")[::2] for word in sys.argv[1:])
circuits = list(csv.DictReader(open(os.path.join(HERE, "circuits.tsv")), delimiter="\t"))
for circuit in circuits:
    circuit["cells"] = set(circuit["is"].split())
    unknown = [cell for cell in circuit["cells"] if cell.partition("=")[2] not in axes.get(cell.partition("=")[0], ())]
    missing = [axis for axis in axes if not any(cell.startswith(axis + "=") for cell in circuit["cells"])]
    if unknown or missing and not (circuit["set"] == "have" and missing == ["device"]):
        sys.exit(f"{circuit['name']}: unknown {unknown}, says nothing of {missing}")
if "have" in words:
    circuits = [c for c in circuits if c["set"] == "have"]
if "made" in words:
    circuits = [c for c in circuits if os.path.exists(os.path.join(words["made"], c["name"] + ".txt"))]
print(len(circuits), "circuits:", ", ".join(f"{n} {s}" for s, n in collections.Counter(c["set"] for c in circuits).items()), "of them held out:", sum(c["held out"] != "" for c in circuits))
wanted = [({f"{axis}={value}"}, why) for axis, values in axes.items() for value, why in values.items()] + [(set(p["cells"]), p["path"]) for p in pairs]
empty = 0
for cells, why in wanted:
    by = [c for c in circuits if cells <= c["cells"]]
    if any(not c["held out"] for c in by):
        continue
    empty += not by
    print("only held out" if by else "EMPTY        ", " ".join(sorted(cells)), "|", why)
print(f"{empty} of {len(wanted)} cells empty: {len(wanted) - len(pairs)} values, {len(pairs)} pairs")
sys.exit(empty > 0)
