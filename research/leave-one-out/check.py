"""Holds README.md and table.tsv against the record by arithmetic of its own: nothing here is table.py's or leave.py's. Exit 0, or it names the number.

    python3 -B check.py"""
import csv
import json
import lzma
import math
import os
import re
import sys
from statistics import median

HERE = os.path.dirname(os.path.abspath(__file__))
read = lambda name: [json.loads(line) for line in lzma.open(f"{HERE}/{name}.jsonl.xz", "rt")]
runs, meets, wrong = read("runs"), read("meets"), []
errors = {(r["circuit"], r["variant"]): r["judged"]["error"][1] for r in [*meets, *runs] if r.get("judged") and r["judged"]["error"]}
hashes = {(r["circuit"], r["variant"]): r["hash"] for r in runs} | {(r["circuit"], r["variant"]): r["1"]["hash"] for r in meets}

# One turn after the other, its runs in the order they ran. A disturbed run is None; `late` is one that began straight behind a run of 0.9 s.
turns, last = {}, None
for r in runs:
    at = (r["circuit"], r["cores"], r["phase"], r["turn"])
    fine = r["seconds"] is not None and r["same"] and r["others"] <= (0.3 if r["seconds"] > 30 else 0.1)
    if fine:
        turns.setdefault(at, []).append((r["bracket"], r["variant"], r["seconds"], last is not None and last[0] == at and last[1] >= 0.9))
    last = (at, r["seconds"])
typical = {key: median(r["seconds"] for r in runs if (r["circuit"], r["cores"]) == key and not r["variant"]) for key in {(r["circuit"], r["cores"]) for r in runs}}
found, again, places = {}, {}, {}
for (circuit, cores, phase, _), of in turns.items():
    full = {k: (s, late) for k, v, s, late in of if not v}
    for k, variant, seconds, late in of:
        key = (circuit, str(cores), variant)
        if not variant:
            if phase != "control" and k - 1 in full and k + 1 in full:
                places.setdefault(key[:2], {}).setdefault((phase, k), []).append(2 * seconds / (full[k - 1][0] + full[k + 1][0]))
            continue
        if k in full and k + 1 in full:
            found.setdefault(key, []).append((2 * seconds / (full[k][0] + full[k + 1][0]), full[k + 1][0] / full[k][0]))
        if cores == 1 and typical[circuit, cores] < 0.9 and not late:
            left = [s for s, quick in (full[j] for j in (k, k + 1) if j in full) if not quick]
            if left:
                again.setdefault(key, []).append(seconds * len(left) / sum(left))
for key, of in found.items():
    if key[1] != "1" or typical[key[0], 1] >= 0.9:
        again[key] = [r for r, _ in of]
wide = {key: max(abs(median(of) - 1) for of in at.values()) for key, at in places.items()}

table = {(r["circuit"], r["cores"], r["without"]): r for r in csv.DictReader(open(HERE + "/table.tsv"), delimiter="\t")}
if table.keys() != found.keys():
    wrong.append(f"rows that only one of the two has: {sorted(table.keys() ^ found.keys())}")
words = {}
for key in table.keys() & found.keys():
    ratio, copy = (median(column) for column in zip(*found[key]))
    values, says = sorted(r for r, _ in found[key]), table[key]
    second, bar = median(again[key]) if key in again else None, wide.get(key[:2])
    for name, mine in (("ratio", ratio), ("copy", copy), ("turns", len(values)), ("recount", second), ("spread", bar)):
        if name == "spread" and bar is None:
            bar = float(says[name])  # a turn with one bracket has no full run between two others; the page says what stands there
        elif (mine is None) != (says[name] == "None") or mine is not None and abs(float(says[name]) - mine) > 6e-5:
            wrong.append(f"{key}: {name} {says[name]}, the record has {mine}")
    # The quarter of the turns nearest to 1, or all where there are fewer than five.
    side = 1 if ratio > 1 else -1
    near = values if side > 0 else values[::-1]
    at = (len(values) + 1) / 4 - 1 if len(values) >= 5 else 0
    low = near[int(at)] + (at - int(at)) * (near[min(int(at) + 1, len(near) - 1)] - near[int(at)])
    differs = abs(ratio - 1) > 0.01 + abs(copy - 1) and (low - 1) * side > 0
    own, whole = errors.get((key[0], key[2])), errors.get((key[0], ""))
    worse = own is None or whole is None or max(own, whole) >= 1e-6 and own > 1.05 * whole
    words[key] = "none" if not differs else "costs" if side > 0 else "undecided" if not (1 - ratio > bar and second is not None and second < 0.99) else "trade" if worse else "gains"
    if words[key] != says["is"]:
        wrong.append(f"{key}: the table says {says['is']}, the record {words[key]}")

# The page: every cell of its grids against the record and every number of the record in a cell; the line of each piece; the gains one by one.
page, seen = open(HERE + "/README.md").read(), set()
names = {key[0].rsplit(".", 1)[0]: key[0] for key in found}
near = lambda text, mine: abs(float(text) - mine) <= 0.51 * 10 ** -len(text.partition(".")[2])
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
                form = "none" if text[0] == "(" else "gains" if text[0] == "*" else "trade" if text.endswith("w") else "undecided" if text.endswith("?") else "costs"
                if not near(number[0], median(r for r, _ in found[key])) or form != words.get(key):
                    wrong.append(f"{key}: the page has {text!r}, the record {median(r for r, _ in found[key]):.4f} and {words.get(key)}")
if found.keys() - seen:
    wrong.append(f"not on the page: {sorted(found.keys() - seen)}")
told = set()
for line in re.findall(r"(?m)^\| `[\w+]+` \| .* \| \d+, \d+, \d+ \| .*\|$", page):
    variant, *spans, counts, same, off, verdict = [c.strip().strip("`") for c in line.strip("|").split("|")]
    told.add(variant)
    keys = [key for key in found if key[2] == variant]
    for cores, span in zip("14", spans):
        mine = [median(r for r, _ in found[key]) for key in keys if key[1] == cores]
        numbers = re.findall(r"\d+\.\d+", span)
        if len(numbers) != 3 * bool(mine) or mine and not all(map(near, numbers, (math.exp(sum(map(math.log, mine)) / len(mine)), min(mine), max(mine)))):
            wrong.append(f"{variant} on {cores}: the page has {span}")
    of, circuits = [words[key] for key in keys], {key[0] for key in keys}
    if counts != f"{of.count('costs')}, {of.count('none') + of.count('undecided')}, {of.count('gains')}" or same.partition(";")[0] != f"{sum(hashes[c, variant] == hashes[c, ''] for c in circuits)} of {len(circuits)}":
        wrong.append(f"{variant}: the page has {counts} and {same}")
    furthest = max((r["from the full"][0] for r in meets if r["variant"] == variant and r["circuit"] in circuits), default=0)
    if f"{furthest:.1e}" != ((re.findall(r"; (\S+) ", same) or ["0.0e+00"])[0]):
        wrong.append(f"{variant}: the page has {same}, the record {furthest:.1e}")
    if verdict != ("costs somewhere" if "gains" in of else "carries" if "costs" in of else "nothing here"):
        wrong.append(f"{variant}: the page says {verdict}")
if {key[2] for key in found} - told - {"final", "torn"}:
    wrong.append(f"pieces without a line: {sorted({key[2] for key in found} - told - {'final', 'torn'})}")
print("\n".join(wrong) or f"{len(found)} numbers of {len(runs)} runs, all as the record has them")
sys.exit(bool(wrong))
