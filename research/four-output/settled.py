#!/usr/bin/env python3
"""When a transient of some periods repeats itself, what a rule that sees it saves, and what the harmonics lose by it (line C of KILL.md).

Usage: settled.py <circuit-spice> <periods> [part of a name]    (needs numpy)
A line a circuit: per share of the tolerance (1, 0.1, 0.01) the periods run when the rule stops and how far the harmonics it gives are from the last period's, over the largest."""
import concurrent.futures
import re
import sys

import numpy as np

import rules

SHARES = (1, 0.1, 0.01)
RELTOL, VNTOL = 1e-3, 1e-6


def judge(case):
    name, kind, deck, tone, _ = case
    period, count = 1 / rules.number(tone), int(sys.argv[2])
    turns = rules.corners(deck, count * period)
    names, rows = rules.transient(sys.argv[1], deck, period / 200, count * period)
    table = rows[:, list(names.values())]
    grid = np.arange(200 * count + 1) * period / 200
    wave = np.stack([np.interp(grid, rows[:, 0], column) for column in table.T], axis=1)
    # Per period from the first on, the largest move of any node from its start to its end, over the tolerance: of its swing in that period.
    moved = []
    for p in range(count):
        within = wave[200 * p:200 * (p + 1) + 1]
        moved.append((abs(within[-1] - within[0]) / (RELTOL * (within.max(axis=0) - within.min(axis=0)) + VNTOL)).max())

    def table_of(p):
        cut = rows[rows[:, 0] < p * period * (1 - 1e-9)]
        # A run lands on its end; the point there is read off the line it lies on.
        end = np.array([[np.interp(p * period, rows[:, 0], column) for column in rows.T]])
        cut = np.concatenate([cut, end])
        return rules.harmonics(cut, period, "lines, 200", turns)[:, list(names.values())]

    last = table_of(count)
    big = abs(last[1:]).max(axis=0)
    swings = big > 5e-4
    found = []
    for share in SHARES:
        for p in range(1, count):    # so many periods have run
            here, before = moved[p - 1], moved[p - 2] if p > 1 else 0
            growth = min(max(1, here / before), 1e3) if before > 0 else 1
            if here * (count - p) * growth ** (count - p) <= share:
                off = np.sqrt((abs(table_of(p) - last) ** 2).sum(axis=0))[swings] / big[swings]
                found.append((p, off.max() if len(off) else 0))
                break
        else:
            found.append((count, 0.0))
    today = rules.transient(sys.argv[1], deck, period / 3200, count * period, rules.CAREFUL)
    truth = rules.harmonics(today[1], period, "cubic, integral", turns)[:, [today[0][one] for one in names]]
    error = np.sqrt((abs(last - truth) ** 2).sum(axis=0))[swings] / big[swings]
    return name, kind, [(p, off) for p, off in found], float(np.median(error)) if len(error) else 0.0, moved[:3] + moved[-1:]


if __name__ == "__main__":
    chosen, seen = [], set()
    for case in rules.decks.every():
        circuit = case[0].rsplit(",", 1)[0] if re.search(r", \d+$", case[0]) and "Gilbert cells" not in case[0] else case[0]
        if case[1] == "oscillator" or case[3].startswith("v(") or circuit in seen or len(sys.argv) > 3 and sys.argv[3] not in circuit:
            continue
        seen.add(circuit)
        chosen.append((circuit, *case[1:]))
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for name, kind, found, today, moved in pool.map(judge, chosen):
            print(f"{name:36} {kind:10}" + "".join(f"  {p:3d} {off:8.1e}" for p, off in found) + f"   today's error {today:.1e}   moved " + " ".join(f"{m:.1e}" for m in moved), flush=True)
