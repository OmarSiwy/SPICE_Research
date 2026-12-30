#!/usr/bin/env python3
"""Who is right where two programs differ: intime.py <the program before> <the program now> <seed> <how many> [silent]
The circuits of `judge.py oneway` of which one program says that a push grows and the other says nothing, run in time by the program before from their operating point, at 25 steps of
the coil's own swing, with and without a kick of 1 uA on the gate. What such a circuit does by itself is a swing at the coil's own speed in the last period, or a distance
between the two runs that grows from part to part of the run. With `silent` those of which neither says anything, to see that the oracle can say no."""
import concurrent.futures
import math
import os
import random
import re
import subprocess
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import judge  # noqa: E402

SILENT = sys.argv[5:] == ["silent"]


def wave(program, deck, node, period, periods, step, kick):
    with tempfile.TemporaryDirectory() as folder:
        with open(f"{folder}/d.cir", "w") as file:
            file.write(f"t\n{deck}ikick 0 {node} pulse(0 {kick:g} {2.1 * period if periods > 3 else step:g} {step:g} {step:g} {5 * step:g})\n.options reltol=1e-6 abstol=1e-15 vntol=1e-9\n.tran {step:g} {periods * period:g} 0 {step:g}\n.end\n")
        subprocess.run([program, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, check=False)
        head, body = open(f"{folder}/o.raw", "rb").read().split(b"Binary:\n", 1)
    names = [name.lower() for name in re.findall(r"(?m)^\s*\d+\s+(\S+)", head.decode().split("Variables:")[-1])]
    rows = np.frombuffer(body[: len(body) // (8 * len(names)) * 8 * len(names)]).reshape(-1, len(names))
    return rows[:, 0], rows[:, names.index(f"v({node})")]


def one(case):
    before, now, number, (deck, card, _) = case
    texts = [judge.ran(program, f"t\n{deck}{card}\n.end\n")[1] for program in (before, now)]
    said = [judge.SAYS.search(text) for text in texts]
    if SILENT and ("this period is not kept" in texts[1] or "NOT COMPLETE" in texts[1]):
        return None  # told by the run in time of P15, or no answer at all
    if (said[0] or said[1]) if SILENT else bool(said[0]) == bool(said[1]):
        return None
    period, henries = 1 / float(card.split()[1]), float(re.search(r"(?m)^lg \S+ \S+ (\S+)", deck)[1])
    fast = 2 * math.pi * math.sqrt(henries * 25e-15)
    step = min(fast / 25, period / 400)
    periods = min(max(4, min(60, int(3e5 * step / period))), 3e6 * step / period)
    runs = [wave(before, deck, "g", period, periods, step, kick) for kick in (0, 1e-6)]
    times = np.linspace((2.2 if periods > 3 else 0) * period, periods * period, 400001)
    far = [part.max() for part in np.array_split(np.abs(np.interp(times, *runs[1]) - np.interp(times, *runs[0])), 12)]
    last = np.interp(np.arange((periods - 1) * period, periods * period, step), *runs[1])
    wide = min(max(int(3 * fast / step), 3), len(last) // 4)
    swing = np.abs(last - np.convolve(last, np.ones(wide) / wide, "same"))[wide:-wide].max()
    rate = math.exp(math.log(far[-1] / far[1]) / (periods - 2.2) * 12 / 10)
    return number, *(one and one[2] for one in said), periods, swing, rate


if __name__ == "__main__":
    before, now, seed, many = *sys.argv[1:3], int(sys.argv[3]), int(sys.argv[4])
    cases = [(before, now, k, judge.meshes(random.Random(seed * 1000003 + k))) for k in range(many)]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        rows = [row for row in pool.map(one, [case for case in cases if re.search(r"(?m)^lg ", case[3][0])]) if row]
    for number, old, new, periods, swing, rate in rows:
        print(f"{number:4} before {old or 'nothing':>14}, now {new or 'nothing':>14} | in time, {periods:4.3g} periods: swings by itself by {swing:.1e} V, a kick grows {rate:.3f} times a period", "" if swing > 1e-2 or rate > 1.01 else "LASTS")
    print(f"{len(rows)} are looked at, {sum(swing > 1e-2 or rate > 1.01 for *_, swing, rate in rows)} of them do not last in time")
