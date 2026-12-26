#!/usr/bin/env python3
"""Drawn decks of `.ic` cards inside subcircuits, in bodies in bodies, by parameters and through ports, against ngspice 47:
the first instant and five moments after it, so that it also sees a change of the first step from given volts.

    python3 -I drawn_starts.py <circuit-spice> <ngspice 47> <decks> [the one deck to print]

Of two cards for one node the outer one holds here wherever it stands (docs/DECISIONS.md NL36), in ngspice the later one. So
ours gets the outer card in front of its calls or behind them, by the draw, and ngspice the same deck with it behind.
Ends with 1 where a node is over 2 mV off, or one of the two gives no answer.
"""
import os
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

BOUND = 2e-3
MOMENTS = (0, 1e-7, 5e-7, 1e-6, 2e-6, 3.9e-6)
TIGHT = "option reltol=1e-6 abstol=1e-15 vntol=1e-10"


def deck(seed):
    """Our cards, ngspice's, and the word behind `.tran`."""
    draw = random.Random(seed)

    def number(low, high):
        return f"{draw.uniform(low, high):.4g}"

    def placed(calls, card):
        """The calls of a body with its own card, for us and for ngspice."""
        return (card + calls if draw.random() < 0.5 else calls + card), calls + card

    head = [f"starts {seed}", f"v1 a 0 {number(-2, 2)}", f"v2 b 0 {number(-2, 2)}"]
    start = draw.choice(["{k}", "{k*2-1}", number(-1, 1)])
    port = f" v(out)={number(-1, 1)}" if draw.random() < 0.3 else ""
    head += [".subckt leaf in out k=0.3", f"r1 in m {number(0.5, 5)}k", f"c1 m 0 {number(0.2, 2)}n", f"r2 m out {number(0.5, 5)}k"]
    head += [f"{draw.choice(['.ic', '.IC'])} v(m)={start}{port}", ".ends", ".subckt mid p q w=0.1", f"c3 t 0 {number(0.2, 2)}n"]
    card = [f".ic v(t)={{w+{number(0, 1)}}}"] if draw.random() < 0.6 else []
    ours, theirs = placed(["x1 p t leaf k={w}", "x2 t q leaf"], card)
    calls = []
    for k in range(draw.randint(1, 3)):
        body = f"mid w={number(-1, 1)}" if draw.random() < 0.6 else f"leaf k={number(-1, 1)}"
        calls += [f"x{k} {draw.choice('ab')} o{k} {body}", f"co{k} o{k} 0 {number(0.2, 2)}n", f"ro{k} o{k} 0 {number(1, 9)}k"]
    outer = placed(calls, [f".ic v(o0)={number(-1, 1)}"] if draw.random() < 0.4 else [])
    return head + ours + [".ends"] + outer[0], head + theirs + [".ends"] + outer[1], " uic" if draw.random() < 0.6 else ""


def at(rows, column, time):
    """The value of a column at a time, on the line between its two points."""
    for before, after in zip(rows, rows[1:]):
        if after[0] >= time:
            return before[column] + (after[column] - before[column]) * (time - before[0]) / (after[0] - before[0])
    return rows[-1][column]


def apart(seed):
    """The largest difference in volts, or what the program without an answer said."""
    ours, theirs, word = deck(seed)
    with tempfile.TemporaryDirectory() as folder:
        with open(folder + "/o.cir", "w") as file:
            file.write("\n".join(ours + [f".tran 20n 4u{word}", "." + TIGHT, ".end", ""]))
        ran = subprocess.run([sys.argv[1], folder + "/o.cir", f"out={folder}/o.csv", "threads=1"], capture_output=True, text=True)
        if ran.returncode != 0 or not os.path.exists(folder + "/o.csv"):
            return "ours: " + (ran.stdout + ran.stderr)[-200:]
        names, *lines = [line.split(",") for line in open(folder + "/o.csv").read().split("\n") if line]
        volts = [name for name in names if name.startswith("v(")]
        mine = [[float(value) for value in line] for line in lines]
        control = [".control", "set wr_singlescale", "set numdgt=12", TIGHT, f"tran 20n 4u 0 5n{word}", "wrdata n.txt " + " ".join(volts), ".endc", ".end", ""]
        with open(folder + "/n.cir", "w") as file:
            file.write("\n".join(theirs + control))
        ran = subprocess.run([sys.argv[2], "-b", "n.cir"], capture_output=True, text=True, cwd=folder)
        if not os.path.exists(folder + "/n.txt"):
            return "ngspice: " + (ran.stdout + ran.stderr)[-200:]
        due = [[float(value) for value in line.split()] for line in open(folder + "/n.txt")]
    return max(abs(at(mine, names.index(name), time) - at(due, k + 1, time)) for time in MOMENTS for k, name in enumerate(volts))


def main():
    if len(sys.argv) < 4:
        raise SystemExit(__doc__)
    if len(sys.argv) > 4:
        ours, _, word = deck(int(sys.argv[4]))
        print("\n".join(ours + [f".tran 20n 4u{word}", ".end"]))
        return
    worst, bad, moved = 0.0, 0, 0
    with ThreadPoolExecutor(6) as pool:
        for seed, off in enumerate(pool.map(apart, range(int(sys.argv[3])))):
            ours, theirs, _ = deck(seed)
            moved += ours != theirs
            if isinstance(off, str) or off > BOUND:
                bad += 1
                print(seed, off)
            if not isinstance(off, str):
                worst = max(worst, off)
    print(f"{sys.argv[3]} decks, {moved} with an outer card in front of its calls, worst {worst:.1e} V, {bad} bad")
    sys.exit(bad != 0)


main()
