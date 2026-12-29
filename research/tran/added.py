#!/usr/bin/env python3
"""The error an arm adds on its own time grid: its distance from the same steps solved to rounding (docs/research/CAMPAIGN.md, "Added error").
    added.py <folder> <driver of today> <deck.txt>... -- <name>=<driver>[,pin=value]...
The limit is the larger of ngspice's own distance (today's driver, the linearised point) and 1% of that arm's total error against a careful run.
An arm whose times are not the converged run's is said to move the grid and judged by judge.py alone."""
import os
import sys

import numpy as np

sys.argv, given = [sys.argv[0], "1", "/dev/null", "/dev/null", "--"], sys.argv
# Every tolerance but chgtol down by 1e4 and trtol up by as much leaves the rule of the step as it is.
source = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "judge.py")).read()
exec(source[: source.rindex("\nmain()")])

folder, today = given[1], given[2]
split = given.index("--")
os.makedirs(folder, exist_ok=True)
arms = [("ngspice's point", today, "bypass=none", "published=linearised")] + [(a.split("=", 1)[0], *a.split("=", 1)[1].split(",")) for a in given[split + 1:]]
largest = {}
for deck in given[3:split]:
    name = os.path.basename(deck)[:-4]
    path = f"{folder}/{name}"
    open(path + ".16.txt", "w").write(re.sub(r"(?m)^tran (\S+)", lambda m: f"tran {float(m[1]) / 16!r}", open(deck).read()))
    fine = run(today, path + ".16.txt", path + ".16.out", 0.1, ["bypass=none", "published=updated"])[0]
    solved = run(today, deck, path + ".solved.out", 1e-4, ["bypass=none", "published=updated", "accuracy.trtol=7e4", "accuracy.chgtol=1e-14", "accuracy.itl4=60"])[0]
    line, limit = f"{name:14}", None
    for arm in arms:
        rows, iterations = run(arm[1], deck, f"{path}.{len(line)}.out", 1, list(arm[2:]))
        if len(rows) != len(solved) or np.abs(rows[:, 0] - solved[:, 0]).max() > 1e-9 * solved[-1, 0]:
            line += f" | {arm[0]}: moves the grid, {len(rows)} points for {len(solved)}"
            continue
        off = np.abs(rows[:, 1:] - solved[:, 1:])
        rms, worst = 1e6 * np.sqrt(np.mean(off ** 2)), 1e6 * off.max()
        if limit is None:
            total = np.abs(rows[:, 1:] - between(fine, corners(deck), rows[:, 0]))
            limit = max(rms, 1e4 * np.sqrt(np.mean(total ** 2))), max(worst, 1e4 * total.max())
            line += f" total {1e3 * np.sqrt(np.mean(total ** 2)):.2f} rms {1e3 * total.max():.1f} worst mV"
        line += f" | {arm[0]}: {rms:.3g} rms {worst:.4g} worst uV, {iterations} it"
        if arm[0] != arms[0][0]:
            line += f", {rms / limit[0]:.3f} {worst / limit[1]:.3f} of the limit"
            largest[arm[0]] = max(largest.get(arm[0], 0), rms / limit[0], worst / limit[1])
    print(line, flush=True)
print("the largest share of the limit:", largest)
