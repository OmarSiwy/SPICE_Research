#!/usr/bin/env python3
"""The trial program with and without its switches on the decks of research/balance/decks.py: python3 -I growth.py <program> <switches, as HB_GROW=1,HB_ONCE=1> [part of a name]
A line a deck: evaluations a device and instructions of the .hb before and after, how it went, and how far each answer is from the same equations solved with
64 harmonics or twice those of today, `reltol` 1e-9, over the swing of the column (twice the sum of its harmonics' sizes). Ends with the medians."""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "balance"))
import decks  # noqa: E402
from corpus import plots_of  # noqa: E402

PERF = "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf"
FULLY = ".options reltol=1e-9 vntol=1e-13 abstol=1e-16 itl1=300\n"


def ran(program, deck, card, switches=()):
    with tempfile.TemporaryDirectory() as folder:
        open(f"{folder}/d.cir", "w").write(f"trial\n{deck}{card}\n.end\n")
        told = subprocess.run([PERF, "stat", "-x,", "-e", "instructions:u", "-o", f"{folder}/count", program, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"],
                              capture_output=True, text=True, timeout=1500, env=os.environ | dict(word.split("=") for word in switches))
        instructions = int(next(line for line in open(f"{folder}/count") if "instructions" in line).split(",")[0])
        text = told.stdout + told.stderr
        if told.returncode < 0 or "EVALS" not in text and ".hb" in card:
            text += f" CRASHED {told.returncode} NOT COMPLETE"
        raw = open(f"{folder}/o.raw", "rb").read() if os.path.exists(f"{folder}/o.raw") else b""
        return instructions, raw, "NOT COMPLETE" not in text and "refused" not in text and len(raw) > 300, text


def table(raw):
    _, columns, rows = plots_of(raw)[0]
    return np.array([[rows.at(row, column) for column in range(1, len(columns))] for row in range(len(rows))])


def off(answer, truth):
    one, two = table(answer), table(truth)
    count = min(len(one), len(two))
    swing = 2 * np.abs(two[1:]).sum(axis=0)
    keep = swing > 1e-6
    return float((np.abs(one[:count] - two[:count]).max(axis=0)[keep] / swing[keep]).max(initial=0)) if keep.any() else 0.0


def judged(case):
    name, kind, deck, tone, harmonics = case
    program, switches = sys.argv[1], sys.argv[2].split(",")
    card = f".hb {tone} {harmonics}"
    empty = ran(program, deck, ".op")[0]
    before, one, had, said_one = ran(program, deck, card)
    after, two, has, said = ran(program, deck, card, switches)
    _, truth, solved, _ = ran(program, deck + FULLY, f".hb {tone} {max(2 * harmonics, 32)}")
    evals = [int(re.search(r"EVALS (\d+)", text).group(1)) if "EVALS" in text else 0 for text in (said_one, said)]
    checks = [sum(map(int, re.findall(r"AGAIN steps=\d+ newton=(\d+)", text))) for text in (said_one, said)]
    warned = ["not kept" in text for text in (said_one, said)]
    how = " ".join(f"{a}{b}" for a, b in re.findall(r"(LOW|LAND) S=\d+ .*?(step=\S+ tail=\S+)", said))[-96:].replace("step=", " ").replace("tail=", "")
    far = [off(raw, truth) if fine and solved else float("nan") for raw, fine in ((one, had), (two, has))]
    return name, kind, checks + ['CRASHED' in said_one + said], evals, before - empty, after - empty, had, has, one == two, far, warned, "true" in "".join(re.findall(r"GROWN (\w+)", said)), how


def main():
    cases = [case for case in decks.every() if len(sys.argv) < 4 or sys.argv[3] in case[0]]
    print(f"{'deck':42}{'kind':11}{'evals':>7}{'after':>7}{'ratio':>7}{'check':>7}{'after':>7}{'Minstr':>9}{'ratio':>7}  {'bytes':6}{'off':>9}{'after':>9}  warned grown  how")
    rows, bad = [], 0
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for name, kind, checks, evals, before, after, had, has, same, far, warned, grown, how in pool.map(judged, cases):
            lost = had and not has
            worse = grown and not far[1] <= far[0] + 1e-6
            silent = warned[0] != warned[1]
            bad += lost + worse + silent + (not grown and not same)
            bad += checks[2]
            rows.append((evals[1] / max(evals[0], 1), after / before, grown, checks[1] / checks[0] if checks[0] else 1))
            print(f"{name:42}{kind:11}{evals[0]:7}{evals[1]:7}{rows[-1][0]:7.2f}{checks[0]:7}{checks[1]:7}{before / 1e6:9.1f}{rows[-1][1]:7.3f}  {'same' if same else 'other':6}{far[0]:9.1e}{far[1]:9.1e}  {'yn'[not warned[0]]}{'yn'[not warned[1]]}  {'grown' if grown else '     '} {'CRASHED ' if checks[2] else ''}{'LOST ' if lost else ''}{'WORSE ' if worse else ''}{'WARNS OTHERWISE ' if silent else ''}{how}", flush=True)
    for label, some in (("all", rows), ("grown", [row for row in rows if row[2]]), ("not grown", [row for row in rows if not row[2]])):
        if some:
            print(f"{label}: {len(some)} decks, evaluations {np.median([row[0] for row in some]):.2f} on the median, {max(row[0] for row in some):.2f} at most; the check's {np.median([row[3] for row in some]):.2f}; instructions {np.median([row[1] for row in some]):.3f}, {max(row[1] for row in some):.3f} at most")
    print(f"{bad} against the lines")


if __name__ == "__main__":
    main()
