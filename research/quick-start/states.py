#!/usr/bin/env python3
"""KILL.md, 1.3 and 1.4: where a new operating point stands. states.py <today's vs-driver> <the new one> [push] <deck.txt>...
The point: the greatest distance of either build's point from its own careful one (tolerances a thousandth), over Newton's bound at the node.
Still: every source at its value at time 0, a careful run of 1 ns from the new point; how far any node moves.
With `push`: today's point moved by up to 1 uV and 1 nV at every node no source holds, sixteen seeds each, the same careful run behind each. A cell is a pair
q and qb or n, or a sense amplifier's s and t; where at least 15 of 16 starts put it on one side, the new point must have it there."""
import concurrent.futures
import os
import random
import re
import subprocess
import sys
import tempfile

PAIRS = ((r"q(\d+_\d+|\d+)", "qb{}"), (r"q(\d+_\d+)", "n{}"), (r"s(\d+)", "t{}"))
CAREFUL = ["accuracy.reltol=1e-06", "accuracy.vntol=1e-09", "accuracy.abstol=1e-15"]
RELTOL, VNTOL = 1e-3, 1e-6
TODAY, NEW, *rest = sys.argv[1:]
PUSHED = rest[0] == "push"
DECKS = rest[1:] if PUSHED else rest


def solve(driver, text, pins=()):
    with tempfile.TemporaryDirectory() as room:
        open(f"{room}/deck.txt", "w").write(text)
        subprocess.run([driver, f"{room}/deck.txt", f"{room}/out", "workers=1", "repeats=1", *pins], capture_output=True, timeout=900)
        said = open(f"{room}/out").read()
    if "\nstatus complete" not in said:
        return None
    columns = [w[2:-1] if w.startswith("v(") else None for w in re.search(r"^columns (?:all )?(.*)$", said, re.M)[1].split()]
    rows = [[float(v) for v in line.split()[1:]] for line in said.splitlines() if line.startswith("row")]
    return [{name: value for name, value in zip(columns, row) if name} for row in rows]


def still(text, volts):
    """The deck with every source at rest, starting from `volts`."""
    out = []
    for line in text.splitlines():
        w = line.split()
        if not w or w[0] in ("nodeset", "watch", "op", "ac", "dc", "toggle", "crossing"):
            continue
        if w[0] in ("vpulse", "vsine"):
            line = f"vdc {w[1]} {w[2]} {w[3]}"
        if w[0] == "vpwl":
            line = f"vdc {w[1]} {w[2]} {w[4]}"
        if w[0] == "tran":
            continue
        out.append(line)
    return "\n".join([*out, *(f"start {name} {value!r}" for name, value in volts.items()), "tran 5e-11 1e-9"]) + "\n"


TIME = ["bypass=none", "published=updated", "accuracy.itl4=60", *(f"accuracy.{k}={v!r}" for k, v in (("reltol", 1e-6), ("abstol", 1e-15), ("vntol", 1e-9), ("trtol", 7e3)))]


def judge(deck):
    text = open(deck).read()
    at_rest = re.sub(r"(?m)^(tran|ac|dc) .*$", "op", re.sub(r"(?m)^watch .*\n?", "", text))
    points = [solve(driver, at_rest, pins) for driver in (TODAY, NEW) for pins in ((), CAREFUL)]
    name = os.path.basename(deck)[:-4]
    if None in points[2:]:
        return f"{name}: NO POINT, the new one {points[2] is None}, its careful one {points[3] is None}; today {points[0] is None}"
    today, today_careful, new, new_careful = (p and p[0] for p in points)

    def off(a, b):
        return max((abs(a[n] - b[n]) / (RELTOL * max(abs(a[n]), abs(b[n])) + VNTOL) for n in a), default=0)

    before = f"{off(today, today_careful):.2g} today" if today and today_careful else "none today"
    said = f"{name}: off its careful point {before}, {off(new, new_careful):.2g} new"
    after = solve(NEW, still(text, new), TIME)
    said += f"; still: no run" if after is None else f"; still: {max(abs(after[-1][n] - new[n]) for n in new):.1e} V in 1 ns"
    if not PUSHED:
        return said
    held = {l.split()[1] for l in text.splitlines() if l.startswith("v")}
    cells = [(n, other.format(m[1])) for n in new for form, other in PAIRS if (m := re.fullmatch(form, n)) and other.format(m[1]) in new]
    side = lambda point: [(point[a] > point[b]) - (point[a] < point[b]) for a, b in cells]
    top = max(map(abs, new.values()))
    said += f"\n   {len(cells)} cells, {sum(abs(today[a] - today[b]) < top / 10 for a, b in cells)} undecided today, {sum(abs(new[a] - new[b]) < top / 10 for a, b in cells)} new"
    for push in (1e-6, 1e-9):
        sides = []
        for seed in range(1, 17):
            draw = random.Random(f"{name} {seed}")
            run = solve(NEW, still(text, {n: v if n in held else v + draw.uniform(-push, push) for n, v in today.items()}), TIME)
            if run is not None:
                sides.append([s if abs(run[-1][a] - run[-1][b]) > top / 2 else 0 for s, (a, b) in zip(side(run[-1]), cells)])
        sums = [sum(column) for column in zip(*sides)]
        alike = [i for i, s in enumerate(sums) if abs(s) >= len(sides) - 2 and s != 0]
        wrong = sum(sums[i] * side(new)[i] < 0 for i in alike)
        said += f"\n   push {push:g}: {len(sides)} starts, {sum(map(abs, (s for r in sides for s in r)))} of {len(sides) * len(cells)} decided, {len(alike)} cells on one side in 15 of 16, of these {wrong} elsewhere in the new point"
    return said


with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("AT_ONCE", "6"))) as crew:
    for said in crew.map(judge, DECKS):
        print(said, flush=True)
