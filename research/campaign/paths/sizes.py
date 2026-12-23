#!/usr/bin/env python3
"""What a circuit is to the card's loop, from its deck: python3 sizes.py <case> ...     (decks in $TESTBED_DATA/cases)

Blocks as ideas/cg-couple.cpp by=block makes them: unknowns joined by resistors, nets of over 128 of them apart (supply
meshes), the rest joined by channels too.
"""
import os
import sys

import numpy as np

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
G = [(0, 0), (0, 1), (0, 3), (3, 0), (3, 3)]
C = [(a, b) for a in (0, 1, 3) for b in (0, 1, 3)]


def sizes(case):
    lines = [line.split() for line in open(f"{DATA}/cases/{case}.txt")]
    fixed = {"0"} | {w[1] for w in lines if w[0] in ("vdc", "vpulse")}
    unknown = {w[1]: 0 for w in lines if w[0] == "node" and w[1] not in fixed}
    for i, k in enumerate(unknown):
        unknown[k] = i
    at = lambda name: unknown.get(name, -1)
    devices = [[at(x) for x in w[2:6]] for w in lines if w[0] == "m"]
    wires = [[at(w[1]), at(w[2])] for w in lines if w[0] == "r"]
    caps = [[at(w[1]), at(w[2])] for w in lines if w[0] == "c"]
    n = len(unknown)
    parent = list(range(n))

    def find(i):
        while parent[i] != i:
            parent[i] = parent[parent[i]]
            i = parent[i]
        return i
    for a, b in wires:
        if a >= 0 and b >= 0:
            parent[find(a)] = find(b)
    wide = np.bincount([find(i) for i in range(n)], minlength=n)
    rail = [wide[find(i)] > 128 for i in range(n)]
    for d in devices:
        if d[0] >= 0 and d[2] >= 0 and not rail[d[0]] and not rail[d[2]]:
            parent[find(d[0])] = find(d[2])
    block = np.bincount([find(i) for i in range(n)], minlength=n)
    block = block[block > 0]
    entries = {(i, i) for i in range(n)}
    items = 0
    for d in devices:
        free = [x >= 0 for x in d]
        for a in d:
            for b in d:
                if a >= 0 and b >= 0:
                    entries.add((a, b))
        for M in (G, C):
            for r in range(4):
                for k in range(4):
                    items += free[r] and free[k] and sum((r == 2 or a == r) and (k == 2 or b == k) for a, b in M)
    for a, b in wires + caps:
        if a >= 0 and b >= 0:
            entries |= {(a, b), (b, a)}
    return dict(unknowns=n, devices=len(devices), entries=len(entries), items=int(items), free=sum(x >= 0 for d in devices for x in d), linear=len(wires) + len(caps),
                blocks=len(block), largest=int(block.max()), squares=int((block.astype(np.int64) ** 2).sum()))


if __name__ == "__main__":
    for case in sys.argv[1:]:
        print(case, sizes(case))
