#!/usr/bin/env python3
"""The error of runs with events against a careful one (docs/DECISIONS.md SC18).

    python3 against.py <ngspice 47> <careful longest step> <deck> <options> <names, comma> <name>=<circuit-spice>...

The careful run is ngspice 47's at `reltol=1e-6` and the longest step given; `by=<circuit-spice>` takes that program's instead. The error is
the rms over 40,000 equal times of each vector named, over the vector's own rms change in the careful run.
"""
import os
import re
import sys
import tempfile

import stops

HERE = os.path.dirname(os.path.abspath(__file__))
TIMES = 40000


def at(times, vector, grid):
    out, k = [], 0
    for t in grid:
        while k + 2 < len(times) and times[k + 1] < t:
            k += 1
        a, b = times[k], times[k + 1]
        out.append(vector[k] + (vector[k + 1] - vector[k]) * min(1, max(0, (t - a) / (b - a))) if b > a else vector[k + 1])
    return out


def main():
    ngspice, careful, name, options, vectors = sys.argv[1:6]
    programs = dict(w.split("=", 1) for w in sys.argv[6:])
    by = programs.pop("by", ngspice)
    path = os.path.join(HERE, "decks", name + ".cir")
    text = open(path).read()
    words = re.search(r"^\.tran\s+(\S+)\s+(\S+)", text, re.M)
    end = stops.seconds(words[2])
    fine = re.sub(r"^(\.tran\s+\S+\s+\S+)", rf"\1 0 {careful}", text, count=1, flags=re.M)
    fine = re.sub(r"^\.tran", ".options reltol=1e-6\n.tran", fine, count=1, flags=re.M)
    grid = [end * (k + .5) / TIMES for k in range(TIMES)]
    stops.SECONDS = 3000
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        truth = stops.run(by, fine, folder)
        want = {v: at(truth["time"], truth[v], grid) for v in vectors.split(",")}
        print(f"{name} {options}: careful run {len(truth['time'])} points to {truth['time'][-1] / end:.3f} of the end")
        for label, program in [("ngspice", ngspice)] + list(programs.items()):
            got = stops.run(program, stops.deck_at(path, options), folder)
            if not got or got["time"][-1] < end * (1 - 1e-9):
                print(f"   {label:8} stops")
                continue
            line = []
            for v, w in want.items():
                middle = sum(w) / TIMES
                swing = (sum((a - middle) ** 2 for a in w) / TIMES) ** .5
                line.append(f"{v} {(sum((a - b) ** 2 for a, b in zip(at(got['time'], got[v], grid), w)) / TIMES) ** .5 / swing:.3e}")
            print(f"   {label:8} {len(got['time']):7} points, error " + ", ".join(line))


if __name__ == "__main__":
    main()
