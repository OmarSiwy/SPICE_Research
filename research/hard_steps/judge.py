#!/usr/bin/env python3
"""Drawn circuits by four programs: ours, the one before, ngspice 47, and careful runs of both (docs/DECISIONS.md T20 to T22). Who ends, who is lost, and how far each is from the careful run.

    OURS=<circuit-spice> BEFORE=<circuit-spice of main> NG=<ngspice 47> [KEEP=<folder>] python3 judge.py <converters|bipolars> <first seed> <count>      needs numpy

464 converters are some ten minutes the first time, for the careful runs, and two after that: of them and of the two other programs KEEP holds what is compared, every column at 4,000
even times with its least and its most, 200 KB a run. Judged are the circuits whose careful runs agree within 0.5% and 3% of a swing. Wrong: over 5% of a node's swing off (rms), or a swing off by a tenth.
Exit 1: a run that BEFORE ends is lost, or one that was right is wrong, or fewer end than with ngspice. On main f7edb8fc 415 converters end for ngspice's 457, and 367 bipolars for 400; with T20 to T22 463 and 400."""
import hashlib
import os
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

import numpy as np

KEEP = os.environ.get("KEEP", os.path.join(tempfile.gettempdir(), "hard_steps"))


def last_plot(path):
    """The names and the rows of the last real plot of a raw file, None where there is none."""
    data, found, at = open(path, "rb").read() if os.path.exists(path) else b"", None, 0
    while (k := data.find(b"Binary:\n", at)) >= 0:
        head, at = data[at:k].decode("latin1"), k + 8
        columns, rows = (int(re.search(rf"No\. {word}: *(\d+)", head)[1]) for word in ("Variables", "Points"))
        size = 8 * columns * rows * (2 if "complex" in head.lower() else 1)
        if "complex" not in head.lower() and rows:
            names = [line.split()[1].lower() for line in head.partition("Variables:\n")[2].splitlines() if len(line.split()) >= 3][:columns]
            found = names, np.frombuffer(data[at:at + size]).reshape(rows, columns)
        at += size
    return found


def ran(who, text, seconds=250):
    """A run cut to what is compared: names, times, values, its points, the hash of its bytes."""
    folder = tempfile.mkdtemp(prefix="hard")
    try:
        open(f"{folder}/deck.cir", "w").write(text)
        words = ["-b", "-r", "o.raw", "deck.cir"] if who == "NG" else ["deck.cir", "out=o.raw", "format=raw", "threads=1"]
        try:
            subprocess.run([os.environ[who], *words], cwd=folder, stdin=subprocess.DEVNULL, capture_output=True, timeout=seconds)
        except subprocess.TimeoutExpired:
            pass
        plot = last_plot(f"{folder}/o.raw")
    finally:
        shutil.rmtree(folder, ignore_errors=True)
    if plot is None:
        return dict(n=np.array([], str), t=np.zeros(0), v=np.zeros((0, 0)), p=0, h="")
    names, rows = plot
    t = rows[:, 0]
    at = np.unique(np.concatenate([np.linspace(t[0], t[-1], 4000), t[rows[:, 1:].argmin(0)], t[rows[:, 1:].argmax(0)]]))
    values = np.stack([np.interp(at, t, column) for column in rows.T[1:]], 1).astype(np.float32)
    return dict(n=np.array(names[1:]), t=at, v=values, p=len(t), h=hashlib.sha1(rows.tobytes()).hexdigest())


def kept(key, make):
    path = f"{KEEP}/{key}.npz"
    if not os.path.exists(path):
        os.makedirs(KEEP, exist_ok=True)
        with open(path + ".new", "wb") as file:
            np.savez_compressed(file, **make())
        os.replace(path + ".new", path)
    with np.load(path) as held:
        return {name: held[name] for name in held}


def off(a, b):
    """The largest rms distance of a node's wave over b's swing, and the largest error of a swing."""
    far, swing = 0.0, 0.0
    for k, name in enumerate(b["n"]):
        if name.startswith("i(v") or name not in a["n"]:  # a source's current is spikes
            continue
        mine, true, most = a["v"][:, list(a["n"]).index(name)], b["v"][:, k], max(np.ptp(b["v"][:, k]), 1e-3)
        at = np.linspace(b["t"][0], b["t"][-1], 4000)
        far = max(far, float(np.sqrt(np.mean((np.interp(at, a["t"], mine) - np.interp(at, b["t"], true)) ** 2)) / most))
        swing = max(swing, float(abs(np.ptp(mine) - np.ptp(true)) / most))
    return far, swing


def main():
    kind, first, count = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
    drawn = __import__(kind)

    def one(seed):
        name, cards, tran, uic, step = drawn.draw(seed)
        end = float(tran.split()[2])
        ends = lambda run: run["p"] > 0 and run["t"][-1] > 0.999 * end

        def careful(who):
            for options in drawn.CAREFUL:
                run = ran(who, f"{cards}.options {options}\n{tran} 0 {step / 20:.4g}{uic}\n.end\n", 100)
                if ends(run):
                    break
            return run

        typed = f"{cards}{tran}{uic}\n.end\n"
        mark = f"{kind}-{seed}"
        runs = {"OURS": ran("OURS", typed)} | {who: kept(f"{mark}-{who}", lambda who=who: ran(who, typed)) for who in ("BEFORE", "NG")}
        truth = {who: kept(f"{mark}-{who}-careful", lambda who=who: careful(who)) for who in ("BEFORE", "NG")}
        if not ends(truth["BEFORE"]) and ends(truth["NG"]):
            truth["BEFORE"] = kept(f"{mark}-OURS-careful", lambda: careful("OURS"))
        far = {}
        if all(map(ends, truth.values())):
            apart = off(truth["BEFORE"], truth["NG"])
            if apart[0] < 5e-3 and apart[1] < 0.03:
                far = {who: off(run, truth["NG"]) for who, run in runs.items() if ends(run)}
        return seed, name, {who for who, run in runs.items() if ends(run)}, far, runs["OURS"]["h"] == runs["BEFORE"]["h"], {who: int(run["p"]) for who, run in runs.items()}

    with ThreadPoolExecutor(8) as pool:
        rows = list(pool.map(one, range(first, first + count)))
    print(f"{count} {kind}; end:", ", ".join(f"{who} {sum(who in row[2] for row in rows)}" for who in ("OURS", "BEFORE", "NG")), "; the bytes of before:", sum(row[4] for row in rows))
    lost = [row[0] for row in rows if "BEFORE" in row[2] and "OURS" not in row[2]]
    print("lost:", lost, " stop where ngspice ends:", [row[0] for row in rows if "NG" in row[2] and "OURS" not in row[2]], " end where ngspice stops:", [row[0] for row in rows if "OURS" in row[2] and "NG" not in row[2]])
    wrong = lambda far: far[0] > 0.05 or far[1] > 0.1
    both = [row for row in rows if {"OURS", "BEFORE"} <= row[3].keys()]
    worse = [row[0] for row in both if wrong(row[3]["OURS"]) and not wrong(row[3]["BEFORE"])]
    print("right before and wrong now:", worse, " wrong before and right now:", [row[0] for row in both if wrong(row[3]["BEFORE"]) and not wrong(row[3]["OURS"])])
    for who in ("BEFORE", "OURS", "NG"):
        far = sorted(row[3][who][0] for row in both if who in row[3])
        if far:
            print(f"{who:6} of {len(far)} judged: rms median {far[len(far) // 2]:.2e}, 90 of 100 under {far[int(0.9 * (len(far) - 1))]:.2e}, a swing off by a tenth in {sum(row[3][who][1] > 0.1 for row in both if who in row[3])}")
    print("points", sum(row[5]["BEFORE"] for row in both), "to", sum(row[5]["OURS"] for row in both))
    ending = {who: sum(who in row[2] for row in rows) for who in ("OURS", "NG")}
    return bool(lost or worse or ending["OURS"] < ending["NG"])


if __name__ == "__main__":
    sys.exit(main())
