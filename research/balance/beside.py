#!/usr/bin/env python3
"""Two programs on every deck: python3 -I beside.py <before> <after> [small | pss] [part of a name]
`.hb` of the decks of decks.py; `small`: the small signals of cases.py; `pss`: `.pss` of 256 steps on each circuit of decks.py once.
A line a deck: the instructions of the analysis in millions (without the reading and the operating point), their ratio, whether the answers are the same bytes, and
otherwise how far apart they are over the largest value of a column. Ends with compared, different, and without an answer from either."""
import concurrent.futures
import os
import subprocess
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import count  # noqa: E402
import decks  # noqa: E402
from corpus import plots_of  # noqa: E402  (research/frontend, which judges.py puts on the path)


def ran(program, deck, card):
    with tempfile.TemporaryDirectory() as folder:
        open(f"{folder}/d.cir", "w").write(f"trial\n{deck}{card}\n.end\n")
        told = subprocess.run([count.PERF, "stat", "-x,", "-e", "instructions:u", "-o", f"{folder}/count", program, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, text=True, timeout=1500)
        instructions = int(next(line for line in open(f"{folder}/count") if "instructions" in line).split(",")[0])
        text = told.stdout + told.stderr
        raw = open(f"{folder}/o.raw", "rb").read() if os.path.exists(f"{folder}/o.raw") else b""
        return instructions, raw, "NOT COMPLETE" not in text and "refused" not in text and len(raw) > 300


def apart(one, two):
    worst = 0
    for (_, columns, a), (_, _, b) in zip(plots_of(one), plots_of(two)):
        a, b = (np.array([[abs(rows.at(row, column)) for column in range(1, len(columns))] for row in range(len(rows))]) for rows in (a, b))
        if a.shape != b.shape:
            return float("inf")
        # A column that is rounding beside the others, as a sideband held at zero, is no difference.
        worst = max(worst, float((np.abs(a - b).max(axis=0) / np.maximum(np.abs(a).max(axis=0), 1e-12 * np.abs(a).max(initial=1e-18))).max(initial=0)))
    return worst


def judged(case):
    name, kind, deck, card = case
    empty = count.counted(sys.argv[2], deck, ".op")[0]
    (before, one, had), (after, two, has) = (ran(program, deck, card) for program in sys.argv[1:3])
    return name, kind, before - empty, after - empty, had, has, one == two, 0 if one == two or not (had and has) else apart(one, two)


def main():
    part = next((word for word in sys.argv[3:] if word not in ("small", "pss")), "")
    if "pss" in sys.argv[3:]:
        once = {(deck, tone): (name.rsplit(",", 1)[0], kind, deck, f".pss {tone} 256") for name, kind, deck, tone, _ in decks.every() if part in name}
        table = list(once.values())
    elif "small" in sys.argv[3:]:
        import cases
        table = [case for case in cases.every() if part in case[0]]
    else:
        table = [(name, kind, deck, f".hb {tone} {harmonics}") for name, kind, deck, tone, harmonics in decks.every() if part in name]
    print(f"{'deck':44}{'kind':11}{'before':>10}{'after':>10}{'ratio':>7}  answers")
    ratios, different, without = [], 0, 0
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for name, kind, before, after, had, has, same, off in pool.map(judged, table):
            said = "no answer from either" if not had and not has else "only from one" if had != has else "same bytes" if same else f"{off:.1e} apart"
            different += had != has or had and not same
            without += not had and not has
            ratios.append(after / before)
            print(f"{name:44}{kind:11}{before / 1e6:10.1f}{after / 1e6:10.1f}{after / before:7.3f}  {said}", flush=True)
    print(f"{len(table)} compared, {different} different, {without} without an answer from either; the ratio {np.median(ratios):.3f} on the median, {max(ratios):.3f} at most")


if __name__ == "__main__":
    main()
