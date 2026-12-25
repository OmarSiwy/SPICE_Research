#!/usr/bin/env python3
"""How much of a circuit switches: the share of its transistors with a terminal that moves by half the supply in the run, on our own run.

    python3 -B switching.py driver=<vs-driver> [workers=4] [folder=/dev/shm] <deck.txt>...

A speed at which we skip what rests says little without this share beside it (docs/paper/numbers.tsv, `switching`). The supply is the largest
level of a voltage source; without one, the largest swing. (Half of the largest swing, tried first, hangs on one node: gates kick `logic_10k`'s to 2.25 V over
1.2 V, which made 7% of 10.) The driver writes every unknown at every point into `folder` (20 bytes a value: 3 GB for layout_rw); here each keeps its least and most alone.
One line a deck: name, share, transistors, the supply, points, the run's end.
"""
import os
import subprocess
import sys
import tempfile

import numpy as np

o = {"workers": "4", "folder": "/dev/shm"} | dict(w.split("=", 1) for w in sys.argv[1:] if "=" in w)


def level(words):
    """The largest level of a voltage source's line in volts, 0 for another element."""
    values = [abs(float(v)) for v in words[3:]]
    return {"vdc": lambda: values[0], "vpulse": lambda: max(values[:2]), "vsine": lambda: values[0] + values[1], "vexp": lambda: max(values[:2]),
            "vpwl": lambda: max(values[1::2])}.get(words[0], lambda: 0.0)() if words[0].startswith("v") else 0.0


for path in (w for w in sys.argv[1:] if "=" not in w):
    name, lines = os.path.basename(path).removesuffix(".txt"), open(path).read().split("\n")
    nodes = {line.split()[1] for line in lines if line.startswith("node ")}
    cards = {w[1]: w[2] for w in (line.split() for line in lines) if w and w[0] == "card"}
    # `m <card> d g s b`, and `x <card> <multiplier> <node>...`: the elements with a card that are no diode.
    transistors = [[n for n in w[2:] if n in nodes] for w in (line.split() for line in lines) if w and (w[0] == "m" or w[0] == "x" and "diode" not in cards.get(w[1], ""))]
    if not transistors:
        print(f"{name}\t-\tno transistor", flush=True)
        continue
    with tempfile.TemporaryDirectory(dir=o["folder"]) as work:
        deck, out = os.path.join(work, "deck.txt"), os.path.join(work, "out")
        open(deck, "w").write("\n".join(line for line in lines if not line.startswith("watch") and line.strip()) + "\n")
        done = subprocess.run([o["driver"], deck, out, f"workers={o['workers']}", "repeats=1"], capture_output=True, text=True)
        status, columns, points, least, most = done.stderr.strip()[-120:] or "no answer", [], 0, None, None
        for line in open(out) if os.path.exists(out) else ():
            if line.startswith("status "):
                status = line.split()[1]
            elif line.startswith("columns "):
                columns = [w for w in line.split()[1:] if w != "all"]
            elif line.startswith("row "):
                row = np.array(line.split()[1:], dtype=float)
                least, most, points = (row, row, 1) if points == 0 else (np.minimum(least, row), np.maximum(most, row), points + 1)
    if status != "complete" or not points:
        print(f"{name}\t-\t{status}", flush=True)
        continue
    at = {column[2:-1]: k for k, column in enumerate(columns) if column.startswith("v(")}
    swings = {n: most[at[n]] - least[at[n]] for terminals in transistors for n in terminals if n in at}
    supply = max((level(line.split()) for line in lines if line.startswith("v")), default=0) or max(swings.values())
    moved = sum(any(swings.get(n, 0) >= 0.5 * supply for n in terminals) for terminals in transistors)
    print(f"{name}\t{moved / len(transistors):.3f}\t{len(transistors)}\t{supply:.3g} V\t{points} points\tto {most[columns.index('time')]:.3g} s", flush=True)
