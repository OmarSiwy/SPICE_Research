"""Holds README.md and table.tsv against the record by arithmetic of its own: nothing here is table.py's or leave.py's. Exit 0, or it names the number.

    python3 -B check.py"""
import csv
import json
import lzma
import os
import re
import statistics
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
read = lambda name: [json.loads(line) for line in lzma.open(f"{HERE}/{name}.jsonl.xz", "rt")]
runs, wrong = read("runs"), []
errors = {(r["circuit"], r["variant"]): r["judged"]["error"][1] for r in [*read("meets"), *runs] if r.get("judged") and r["judged"]["error"]}

# The runs that count, in the order they ran: each variant between the full run before it and the one behind it.
turns = {}
for r in runs:
    if r["seconds"] is not None and r["same"] and r["others"] <= (0.3 if r["seconds"] > 30 else 0.1):
        turns.setdefault((r["circuit"], r["cores"], r["phase"], r["turn"]), []).append(r)
found = {}
for (circuit, cores, _, _), of in turns.items():
    full = {r["bracket"]: r["seconds"] for r in of if not r["variant"]}
    for r in of:
        k = r["bracket"]
        if r["variant"] and k in full and k + 1 in full:
            found.setdefault((circuit, str(cores), r["variant"]), []).append((2 * r["seconds"] / (full[k] + full[k + 1]), full[k + 1] / full[k]))

table = {(r["circuit"], r["cores"], r["without"]): r for r in csv.DictReader(open(HERE + "/table.tsv"), delimiter="\t")}
if table.keys() != found.keys():
    wrong.append(f"rows that only one of the two has: {sorted(table.keys() ^ found.keys())}")
words = {}
for key in table.keys() & found.keys():
    ratio, copy = (statistics.median(column) for column in zip(*found[key]))
    values, says = sorted(r for r, _ in found[key]), table[key]
    for name, mine in (("ratio", ratio), ("copy", copy), ("turns", len(values))):
        if abs(float(says[name]) - mine) > 6e-5:
            wrong.append(f"{key}: {name} {says[name]}, the record has {mine:.4f}")
    # The quarter of the turns nearest to 1, or all where there are fewer than five.
    side = 1 if ratio > 1 else -1
    near = values if side > 0 else values[::-1]
    at = (len(values) + 1) / 4 - 1 if len(values) >= 5 else 0
    low = near[int(at)] + (at - int(at)) * (near[min(int(at) + 1, len(near) - 1)] - near[int(at)])
    differs = abs(ratio - 1) > 0.01 + abs(copy - 1) and (low - 1) * side > 0
    own, whole = errors.get((key[0], key[2])), errors.get((key[0], ""))
    worse = own is None or whole is None or max(own, whole) >= 1e-6 and own > 1.05 * whole
    words[key] = "none" if not differs else "costs" if side > 0 else "trade" if worse else "gains"
    if words[key] != says["is"]:
        wrong.append(f"{key}: the table says {says['is']}, the record {words[key]}")

# The page's grids: every cell against the record, and every number of the record in a cell.
page, seen = open(HERE + "/README.md").read(), set()
names = {key[0].rsplit(".", 1)[0]: key[0] for key in found}
for block in re.findall(r"(?m)^\| Without, (\d) cores? \| (.*) \| Mean \|\n\|[-|]+\n((?:\|.*\n)+)", page):
    circuits = [names.get(c.strip("` "), c) for c in block[1].split("|")]
    for line in block[2].strip().split("\n"):
        cells = [c.strip() for c in line.strip("|").split("|")]
        variant = re.match(r"`([\w+]+)`", cells[0])[1]
        for circuit, text in zip(circuits, cells[1:]):
            key, number = (circuit, block[0], variant), re.search(r"\d+\.\d+", text)
            if bool(number) != (key in found):
                wrong.append(f"{key}: the page has {text!r}")
            elif number:
                seen.add(key)
                form = "none" if text[0] == "(" else "gains" if text[0] == "*" else "trade" if text.endswith("w") else "costs"
                ratio = statistics.median(r for r, _ in found[key])
                if abs(float(number[0]) - ratio) > (6e-3 if len(number[0].split(".")[1]) == 2 else 6e-4) or form != words.get(key):
                    wrong.append(f"{key}: the page has {text!r}, the record {ratio:.4f} and {words.get(key)}")
if found.keys() - seen:
    wrong.append(f"not on the page: {sorted(found.keys() - seen)}")
print("\n".join(wrong) or f"{len(found)} numbers of {len(runs)} runs, all as the record has them")
sys.exit(bool(wrong))
