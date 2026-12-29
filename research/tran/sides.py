#!/usr/bin/env python3
"""On which side do the cells of a circuit that begins undecided fall? KILL.md, 8.
    sides.py <today's driver> <the other driver> <into.tsv> <deck.txt>... [starts=16] [at_once=4] [push=1e-6]
Each start is the deck's own operating point, every node that no source holds moved by up to `push` volts, evenly drawn by `random.Random("<deck> <start>")`; all runs of a start
begin at the same numbers and solve no operating point. A cell is a pair q, qb or q, n, or a sense amplifier's s, t. It is on the wrong side where the sign of its difference is
not the careful run's at the end, or at the first point at which all the careful run's cells are over half the supply apart. One line a start: cells, those decided at the end, and how many each arm has wrong."""
import concurrent.futures
import os
import random
import re
import subprocess
import sys
import tempfile

import numpy as np

TOLERANCES = {"reltol": 1e-3, "abstol": 1e-12, "vntol": 1e-6}
PAIRS = ((r"q(\d+_\d+|\d+)", "qb{}"), (r"q(\d+_\d+)", "n{}"), (r"s(\d+)", "t{}"))
ARMS = ("a hundredth", "ngspice's point", "updated", "replay")


def run(driver, deck, folder, tag, scale=1, pins=()):
    out = f"{folder}/{tag}.out"
    # Every tolerance but chgtol down and trtol up by as much leaves the rule of the step as it is.
    given = [f"accuracy.{k}={float(v * scale)!r}" for k, v in TOLERANCES.items()] + [f"accuracy.trtol={7 / scale!r}"]
    subprocess.run([driver, deck, out, "workers=1", "repeats=1", *given, *pins], check=True, capture_output=True)
    text = open(out).read()
    os.remove(out)
    if "\nstatus complete" not in text:
        sys.exit(f"{deck} {tag} has no answer")
    place = {w[2:-1]: i for i, w in enumerate(re.search(r"^columns (.*)$", text, re.M)[1].split()) if w.startswith("v(")}
    return place, np.array([[float(v) for v in line.split()[1:]] for line in text.split("\n") if line.startswith("row")])


def start(job):
    path, k, push = job
    name = os.path.basename(path)[:-4]
    text = re.sub(r"(?m)^watch .*\n?", "", open(path).read())
    held = {l.split()[1] for l in text.split("\n") if l.startswith(("vdc", "vpulse"))}
    with tempfile.TemporaryDirectory() as folder:
        open(folder + "/op.txt", "w").write(re.sub(r"(?m)^tran .*$", "op", text))
        place, rows = run(sys.argv[1], folder + "/op.txt", folder, "op")
        draw = random.Random(f"{name} {k}")
        at = {n: v if n in held else v + draw.uniform(-push, push) for n, v in zip(place, rows[0][list(place.values())])}
        deck = folder + "/run.txt"
        open(deck, "w").write(re.sub(r"(?m)^(tran .*)$", lambda m: "\n".join(f"start {n} {float(v)!r}" for n, v in at.items()) + "\n" + m[1], re.sub(r"(?m)^nodeset .*\n?", "", text)))
        whole = ["bypass=none", "published=updated"]
        place, careful = run(sys.argv[1], deck, folder, "careful", 1e-4, [*whole, "accuracy.itl4=60"])
        arms = [run(sys.argv[1], deck, folder, "hundredth", 1e-2, [*whole, "accuracy.itl4=60"])[1], run(sys.argv[1], deck, folder, "point", 1, ["bypass=none", "published=linearised"])[1],
                run(sys.argv[1], deck, folder, "updated", 1, whole)[1], run(sys.argv[2], deck, folder, "replay", 1, ["bypass=budget"])[1]]
    cells = [(place[n], place[other.format(m[1])]) for n in place for form, other in PAIRS if (m := re.fullmatch(form, n)) and other.format(m[1]) in place]
    left, right = map(list, zip(*cells))
    apart = careful[:, left] - careful[:, right]
    supply = max(at.values())
    settled = np.flatnonzero((np.abs(apart) > supply / 2).all(axis=1))
    instants = [len(careful) - 1, *settled[:1]]
    wrong = []
    for rows in arms:
        there = [np.array([np.interp(careful[i, 0], rows[:, 0], rows[:, a] - rows[:, b]) for a, b in cells]) for i in instants]
        wrong.append(int(np.logical_or.reduce([np.sign(d) != np.sign(apart[i]) for d, i in zip(there, instants)]).sum()))
    return name, k, len(cells), int((np.abs(apart[0]) < supply / 10).sum()), int((np.abs(apart[-1]) > supply / 2).sum()), 1e12 * careful[settled[0], 0] if len(settled) else float("nan"), *wrong


def main():
    words = [w for w in sys.argv[4:] if "=" not in w]
    asked = dict(w.split("=") for w in sys.argv[4:] if "=" in w)
    jobs = [(path, k, float(asked.get("push", 1e-6))) for path in words for k in range(1, int(asked.get("starts", 16)) + 1)]
    with concurrent.futures.ProcessPoolExecutor(int(asked.get("at_once", 4))) as pool, open(sys.argv[3], "w") as out:
        print("circuit", "start", "cells", "undecided at the start", "decided at the end", "settled at ps", *ARMS, sep="\t", file=out)
        rows = []
        for row in pool.map(start, jobs):
            rows.append(row)
            print(*row[:5], f"{row[5]:.1f}", *row[6:], sep="\t", file=out, flush=True)
    judge(rows)


def judge(rows):
    cells = sum(r[2] for r in rows)
    wrong = np.array([r[6:] for r in rows], float)
    share = wrong / np.array([[r[2]] for r in rows])
    names = [r[0] for r in rows]
    print(f"{'circuit':26}{'cells':>7}{'undecided':>10}" + "".join(f"{a:>18}" for a in ARMS) + "   wrong cells of all starts (starts with one)")
    for name in dict.fromkeys(names):
        own = [i for i, n in enumerate(names) if n == name]
        print(f"{name:26}{rows[own[0]][2]:7}{rows[own[0]][3]:10}" + "".join(f"{f'{int(wrong[own, a].sum())} ({int((wrong[own, a] > 0).sum())})':>18}" for a in range(4)))
        if (wrong[own, 3] > 0).sum() >= 12 and (wrong[own, 1] > 0).sum() <= 4:
            print("   MISSED: replay wrong in 12 starts or more, ngspice's point in 4 or fewer")
    # A start is one draw: its cells hang together. Its circuit's mean is taken out, so the error is that of the draws.
    for what, value in (("all cells together", (wrong[:, 3] - wrong[:, 1]) * len(rows) / cells), ("every circuit alike", share[:, 3] - share[:, 1])):
        inside = value.copy()
        for name in set(names):
            own = [i for i, n in enumerate(names) if n == name]
            inside[own] -= value[own].mean()
        error = np.sqrt((inside ** 2).sum() / (len(rows) - len(set(names))) / len(rows))
        both = [(wrong[:, a].sum() / cells if what[0] == "a" else share[:, a].mean()) for a in range(4)]
        print(f"{what}: shares " + ", ".join(f"{a} {b:.5f}" for a, b in zip(ARMS, both)) + f"; replay less ngspice's point {value.mean():+.5f} +- {error:.5f}: {'held' if value.mean() <= 2 * error else 'MISSED'}")


if __name__ == "__main__":
    main()
