#!/usr/bin/env python3
"""On which decks does the time grid move? By a test, not from memory.

    python3 moves.py <case>[@f|^f],... [--scales 21]

Two solvers of ngspice's equations, the exact factor without replay and candidate A as it is, at tolerances times 0.9995, 1 and 1.0005.
The grid MOVES if their step times part anywhere (by over 1e-6 of a step). Then the scatter: A at so many tolerances from 0.999 to 1.001,
how many different (steps, rejections) it takes and the spread of its iterations. One line of JSON a deck.
"""
import json
import os
import statistics as st
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, "..", "matrix"), os.path.join(HERE, "..", "evaluations")]
import judge  # noqa: E402
import long_steps  # noqa: E402
import numpy as np  # noqa: E402

scales = int(sys.argv.pop(sys.argv.index("--scales") + 1)) if "--scales" in sys.argv else 21
if "--scales" in sys.argv:
    sys.argv.remove("--scales")
judge.subprocess.run(["make", "-s", "-C", judge.TESTBED, f"BUILD={os.path.dirname(judge.BINARY)}"], check=True)
EXACT, A = ["factor=exact", "replay=none", "certify=0"], ["factor=held"]
wave = os.path.join(judge.DATA, f"moves.{os.getpid()}")


def run(case, settings, scale):
    d = judge.simulate(case, "a-timed", [*settings, f"scale={scale:.8g}"], wave)
    if "refused" in d:
        return None
    times = np.array(judge.waveform(wave)[:, 0])
    c = d["counts"]
    return times, (c["steps"], c["rejected"]), c["iterations"]


for name in sys.argv[1].split(","):
    try:
        case = long_steps.deck(name)
        parted = []
        for scale in (.9995, 1, 1.0005):
            a, b = run(case, EXACT, scale), run(case, A, scale)
            if a is None or b is None:
                raise RuntimeError("refused")
            if len(a[0]) != len(b[0]):
                parted.append([scale, "steps", a[1], b[1]])
            else:
                off = np.abs(a[0] - b[0]) / np.maximum(np.diff(a[0], prepend=-1), 1e-30)
                if off.max() > 1e-6:
                    parted.append([scale, "times", float(off.max()), int(off.argmax())])
        many = [run(case, A, .999 + .002 * (k + .5) / scales) for k in range(scales)]
        many = [m for m in many if m]
        i = [m[2] for m in many]
        print(json.dumps({"case": case, "moves": bool(parted), "parted": parted, "kinds": len({m[1] for m in many}), "of": len(many), "steps": [min(m[1][0] for m in many), max(m[1][0] for m in many)],
                          "iterations": [min(i), max(i)], "iterations_sd_percent": round(100 * st.stdev(i) / st.mean(i), 3)}), flush=True)
    except Exception as error:  # a deck that cannot be made or run is said, and the others go on
        print(json.dumps({"case": name, "failed": repr(error)[-300:]}), flush=True)
if os.path.exists(wave):
    os.remove(wave)
