#!/usr/bin/env python3
"""Two cores on the circuits of circuits.tsv: those from given values against ngspice 47 in pairs, the others bit for bit (DECISIONS SC14).

    OLD=<the older core's runs, arms.py errors> python3 given.py        environment as arms.py's, $DRIVER the newer core
"""
import json
import multiprocessing
import os
import re
import statistics as st
import sys

import arms

OLD = {}
for line in open(os.environ["OLD"]):
    row = json.loads(line)
    OLD[row["circuit"], row["arm"], row["scale"]] = row


def before(name, arm, scale):
    return OLD[name, arm, round(scale, 8)]


def mean(rows, what):
    return st.mean(r[what] for r in rows)


def main():
    from_given = {r["circuit"]: bool(re.search(r"^start ", arms.circuit_of(r["circuit"]).core, re.M)) for r in arms.TABLE}
    with multiprocessing.Pool(arms.JOBS) as pool:
        at = arms.SCALES[7]
        rest = [n for n, given in from_given.items() if not given]
        same = lambda r, o: all(r.get(k) == o.get(k) for k in ("rms", "worst", "counts"))
        moved = [r["circuit"] for r in pool.map(arms.one, [(n, "A", at) for n in rest], 1) if not same(r, before(r["circuit"], "A", at))]
        print(len(rest), "circuits from an operating point, arm A at one setting; other bits or counts on:", moved or "none", flush=True)
        for name in (n for n, given in from_given.items() if given):
            once = (name, "47", round(at, 8)) not in OLD
            theirs = [OLD[name, "47 once", 1.0]] if once else [before(name, "47", s) for s in arms.SCALES]
            print(f"{name:22} 47: {theirs[0]['counts']} rms {1e3 * mean(theirs, 'rms'):.4f} worst {1e3 * mean(theirs, 'worst'):.3f} mV", end="")
            for arm in ("A", "default"):
                for when, rows in (("before", [before(name, arm, s) for s in arms.SCALES]), ("now", pool.map(arms.one, [(name, arm, s) for s in arms.SCALES], 1))):
                    print(f" | {arm} {when} {rows[0]['counts']} {mean(rows, 'rms') / mean(theirs, 'rms'):.3f} {mean(rows, 'worst') / mean(theirs, 'worst'):.3f}", end="", flush=True)
            print(flush=True)


if __name__ == "__main__":
    main()
