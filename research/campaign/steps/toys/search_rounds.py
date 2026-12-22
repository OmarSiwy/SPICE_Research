#!/usr/bin/env python3
"""K-section search (ES15-Ksec): K runs a round against bisection with its one run spread over the same workers.

    python3 -I search_rounds.py

A set-up time bracketed in 100 ps, wanted to 0.1 ps; pass or fail is one transient. The speed of one run on a team is the
testbed's modelled time of `sampler_100`: the plain loop, and with the window (r5w-W, this machine's table of 22 Dec).
Kill line, set before the first run: dead under 1.2x at 16 workers, at the best K, against the better of the two loops.
"""
import math

LOOPS = {"plain loop": {1: 1.0, 4: 1.7, 16: 2.0, 64: 2.0}, "window": {1: 1.0, 4: 1.25 * 1.7, 16: 2.71 * 2.0, 64: 3.62 * 2.0}}
RATIO = 100 / .1
halvings = math.ceil(math.log2(RATIO))
print(f"bisection: {halvings} runs in a row")
for name, speed in LOOPS.items():
    for p in (4, 16, 64):
        best = None
        for k in range(1, 65):
            rounds = math.ceil(math.log(RATIO) / math.log(k + 1))
            for team in (t for t in speed if t <= p):
                batches = math.ceil(k / (p // team))
                gain = (halvings / speed[p]) / (rounds * batches / speed[team])
                if best is None or gain > best[0]:
                    best = gain, k, rounds, team
        print(f"  {name:10s} {p:3d} workers: K = {best[1]:2d}, {best[2]} rounds, {best[1] * best[2]} runs on teams of {best[3]}: {best[0]:.2f}x")
