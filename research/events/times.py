#!/usr/bin/env python3
"""The times of a circuit's own events, by many tolerances, against a converged run (docs/DECISIONS.md SC18, its second half).

    python3 times.py <ngspice 47> <circuit-spice of the converged run> <name>=<circuit-spice>...

For each circuit that times itself: the rms, over its events, of the distance between the k-th crossing of a level in the run and in the
converged one (`reltol=1e-6`, the longest step given here), averaged over eleven `reltol` from 0.999e-3 to 1.001e-3; and the points it took.
"""
import concurrent.futures
import os
import re
import sys
import tempfile

import stops

HERE = os.path.dirname(os.path.abspath(__file__))
# Deck: the vector and level that show an event, and the longest step of the converged run.
OWN = {"relax": ("v(c)", 2.5, "0.5n"), "ripple": ("v(sw)", 6, "0.5n"), "ring": ("v(n1)", 2.5, "20p"), "driver": ("v(sw)", 6, "1n"), "trigger": ("v(q)", 2.5, "5n"), "two": ("v(a)", 2.5, "0.5n")}


def crossings(got, vector, level):
    t, v = got["time"], got[vector]
    return [t[k] + (level - v[k]) / (v[k + 1] - v[k]) * (t[k + 1] - t[k]) for k in range(len(t) - 1) if (v[k] < level) != (v[k + 1] < level)]


def one(job):
    program, name, options, longest = job
    text = stops.deck_at(os.path.join(HERE, "decks", name + ".cir"), options)
    if longest:
        text = re.sub(r"^(\.tran\s+\S+\s+\S+)", rf"\1 0 {longest}", text, count=1, flags=re.M)
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        got = stops.run(program, text, folder)
    return crossings(got, *OWN[name][:2]), len(got["time"])


def main():
    stops.SECONDS = 3000
    ngspice, careful = sys.argv[1:3]
    programs = [("ngspice", ngspice)] + [w.split("=", 1) for w in sys.argv[3:]]
    tolerances = [f"reltol={1e-3 * (.999 + .0002 * k):.8g}" for k in range(11)]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        truth = dict(zip(OWN, pool.map(one, [(careful, name, "reltol=1e-6", OWN[name][2]) for name in OWN])))
        got = list(pool.map(one, [(p, name, o, None) for name in OWN for _, p in programs for o in tolerances]))
    k = 0
    for name in OWN:
        want = truth[name][0]
        print(f"{name}: {len(want)} events in the converged run of {truth[name][1]} points")
        for label, _ in programs:
            rows = got[k:k + len(tolerances)]
            k += len(tolerances)
            errors = []
            for times, _ in rows:
                n = min(len(times), len(want))
                errors.append((sum((a - b) ** 2 for a, b in zip(times[:n], want[:n])) / n) ** .5)
            print(f"   {label:8} error of an event's time {1e9 * sum(errors) / len(errors):10.4f} ns (single runs {1e9 * min(errors):.4f} to {1e9 * max(errors):.4f}), {sum(p for _, p in rows) / len(rows):8.0f} points, {len(rows[0][0])} events")


if __name__ == "__main__":
    main()
