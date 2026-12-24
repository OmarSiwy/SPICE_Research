#!/usr/bin/env python3
"""The verdicts of README.md from the runs of arms.py.   python3 judge.py <runs.jsonl> [circuits] [without=<name>,...]

Prints, of each ratio of arms, the mean over all families, by kind, and every circuit over 1.10 or 1.02 with its standard error; with
`circuits` every circuit. Standard errors are of the runs, twenty blocks of neighbours: they say how sure a circuit's number is, not
how other circuits would come out.
"""
import collections
import csv
import json
import math
import os
import statistics as st
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
FLOOR, MEAN, ANY, BLIND = 10e-6, 1.02, 1.10, .9
RATIOS = (("1. published point", "B", "A"), ("2. replay", "C", "B"), ("3. held factor", "D", "C"), ("the paper's: default over 47", "default", "47"),
          ("beside it: A over 47", "A", "47"), ("beside it: D over A", "D", "A"))


def ratio(new, old, what):
    """Mean of `new` over mean of `old` at the scales both have, and its standard error."""
    if len(old) == 1:                                       # ngspice ran once: every run of ours against that one
        old = dict.fromkeys(new, *old.values())
    both = sorted(set(new) & set(old))
    base = st.mean(old[s][what] for s in both)
    d = [new[s][what] / base - old[s][what] / base for s in both]
    if len(d) < 40:
        return 1 + st.mean(d), 0.
    n = len(d) // 20
    return 1 + st.mean(d), st.stdev(st.mean(d[k * n:(k + 1) * n]) for k in range(20)) / 20 ** .5


def mean(values):
    """Geometric mean of (ratio, standard error) pairs, with the error it inherits."""
    m = math.exp(st.mean(math.log(max(v, 1e-9)) for v, _ in values))
    return m, m * math.sqrt(sum((e / max(v, 1e-9)) ** 2 for v, e in values)) / len(values)


def main():
    out = next((w[8:].split(",") for w in sys.argv if w.startswith("without=")), [])
    rows = [r for r in csv.DictReader(open(os.path.join(HERE, "circuits.tsv")), delimiter="\t") if r["circuit"] not in out]
    table = {r["circuit"]: r for r in rows if r["kind"] != "meyer"}
    print("set aside, Meyer's gate charge (README.md):", " ".join(r["circuit"] for r in rows if r["kind"] == "meyer"))
    runs, refused = collections.defaultdict(lambda: collections.defaultdict(dict)), collections.defaultdict(collections.Counter)
    for line in open(sys.argv[1]):
        r = json.loads(line)
        if r["circuit"] not in table:
            continue
        if "refused" in r:
            refused[r["circuit"], r["arm"]][r["refused"]] += 1
        else:
            runs[r["circuit"]][r["arm"]][r["scale"]] = r
    # An error that eight times the care does not lower is none of the steps': the reference's, the deck's or the model's. It
    # would hide what sets two arms apart.
    blind = [n for n, a in runs.items() if a.get("care") and a.get("A") and st.mean(r["rms"] for r in a["A"].values()) > FLOOR
             and next(iter(a["care"].values()))["rms"] > BLIND * st.mean(r["rms"] for r in a["A"].values())]
    print("says nothing, for eight times the care does not lower its error:", " ".join(blind) or "none" if any(a.get("care") for a in runs.values()) else "not asked (arms.py care)")
    for title, new, old in RATIOS:
        for part in (("kinds", "nodes") if new == "D" and old == "C" else ("kinds",)):
            print(f"\n== {title if part == 'kinds' else '4. held factor, circuits with nodes of their own'}: {new} over {old}")
            found, floor, left = {}, [], []
            for name, row in table.items():
                if (row["kind"] == "nodes") != (part == "nodes") or name in blind:
                    continue
                a, b = runs[name].get(new, {}), runs[name].get(old) or (runs[name].get("47 once", {}) if old == "47" else {})
                if not a or not b:
                    left.append(name); continue
                if max(st.mean(r["rms"] for r in side.values()) for side in (a, b)) < FLOOR:
                    floor.append(name); continue
                found[name] = (ratio(a, b, "rms"), ratio(a, b, "worst"), 1e3 * st.mean(r["rms"] for r in b.values()), 1e3 * st.mean(r["worst"] for r in b.values()), len(b))
            families = collections.defaultdict(list)
            for name in found:
                families[table[name]["kind"], table[name]["family"]].append(name)
            for i, what in enumerate(("rms", "worst")) if found else ():
                of = {f: mean([found[n][i] for n in names]) for f, names in families.items()}
                total = mean(list(of.values()))
                over = [n for n in found if found[n][i][0] - 2 * found[n][i][1] > ANY]
                falls = total[0] - 2 * total[1] > MEAN or bool(over)
                kinds = " ".join(f"{k} {mean([v for (kind, _), v in of.items() if kind == k])[0]:.3f}" for k in dict.fromkeys(kind for kind, _ in of))
                print(f"{what:5} mean over {len(of)} families {total[0]:.4f} +- {total[1]:.4f}  {'FALLS' if falls else 'stands'}; over {ANY} on {len(over)} of {len(found)} circuits\n      {kinds}")
            for name, (r, w, base, worst, pairs) in sorted(found.items(), key=lambda x: -max(x[1][0][0], x[1][1][0])):
                if "circuits" in sys.argv or max(r[0], w[0]) > MEAN:
                    print(f"   {name:22} {table[name]['kind']:9} rms {r[0]:.3f}+-{r[1]:.3f} worst {w[0]:.3f}+-{w[1]:.3f}  of {base:.4f} and {worst:.3f} mV, {f'{pairs} pairs' if pairs > 1 else 'ngspice once'}")
            print("   under the floor:", " ".join(floor) or "none", "\n   not judged:", " ".join(left) or "none")
    print("\nrefused:", *(f"{n} {a}: {dict(c)}" for (n, a), c in refused.items()), sep="\n   ")


if __name__ == "__main__":
    main()
