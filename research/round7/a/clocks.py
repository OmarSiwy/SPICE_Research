#!/usr/bin/env python3
"""How few points a waveform needs, node by node: the bound on every form of multirate (LINES.md, B).

    python3 clocks.py <case>[=<waveform>] ...     TESTBED_DATA/cases/<case>.txt, and the points of a run: the testbed's
                                                  waveform=<file>, or ngspice's own beside the deck

Cost of a stretch of 2^j steps: its middle and its end, so 2 points for 2^j; one for a stretch of 2. A row's own step is the
shortest among itself and the nodes it hangs on, a transistor's the shortest among its terminals. Nodes that sources hold
are left out. `alone`: every node by itself, no neighbour asked. `tried`: nobody knows the lengths beforehand; the longest is
tried first, and where it fails its points are paid for and its halves are tried. `followed`: in each block of 32 steps a row
or a transistor starts one level above the one it ended the block before with; failed tries are paid for as well.
`told`: the big step over 32 is made for all and paid for; what it shows of a node, its bend b = |start - 2 middle + end|,
names the length: 32 where b is under 4 tau, half as long for every factor of 8 more; a row and a transistor take the worst
bend among what they hang on. A length named too long is tried, paid for and halved; `missed` is the share of those.
"""
import os
import sys

import numpy as np

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
LEVELS = 5


def read(case, points):
    shape = np.fromfile(points, np.int64, 2)
    table = np.fromfile(points, np.float64, offset=16).reshape(shape[0], shape[1] + 1)
    names, held, devices, joined = {}, {"0"}, [], []
    for line in open(f"{DATA}/cases/{case}.txt"):
        f = line.split()
        if not f: continue
        if f[0] == "node": names[f[1]] = len(names)
        elif f[0] in ("vdc", "vpulse"): held.update(f[1:3])
        elif f[0] in ("r", "c"): joined.append(f[1:3])
        elif f[0] == "m": devices.append(f[2:6])
    zero = len(names)
    at = lambda n: names.get(n, zero)
    free = np.ones(zero + 1, bool)
    free[[at(n) for n in held]] = False
    return table[:, 0], table[:, 1:], np.array([[at(n) for n in d] for d in devices]), np.array([[at(a), at(b)] for a, b in joined], int).reshape(-1, 2), free


def levels(t, x, tau):
    """Per block of 2^LEVELS steps and node and finest step: the longest stretch it may lie in."""
    span = 1 << LEVELS
    count = (len(t) - 1) // span * span
    level = np.zeros((count, x.shape[1]), np.int8)
    holds = None
    for j in range(1, LEVELS + 1):
        width = 1 << j
        good = np.empty((count // width, x.shape[1]), bool)
        for b in range(count // width):
            s = slice(b * width, (b + 1) * width + 1)
            u, v = t[s], x[s]
            if j == 1:
                w = (u[1] - u[0]) / (u[2] - u[0])
                good[b] = np.abs(v[1] - (1 - w) * v[0] - w * v[2]) <= tau
            else:
                a, m, e = u[0], u[width // 2], u[-1]
                la, lm, le = (u - m) * (u - e) / ((a - m) * (a - e)), (u - a) * (u - e) / ((m - a) * (m - e)), (u - a) * (u - m) / ((e - a) * (e - m))
                good[b] = np.abs(v - np.outer(la, v[0]) - np.outer(lm, v[width // 2]) - np.outer(le, v[-1])).max(0) <= tau
        holds = good if holds is None else good & holds[0::2] & holds[1::2]
        level[np.repeat(holds, width, axis=0)] = j
    return level


def main():
    cost = np.array([1, .5, .5, .25, .125, .0625])
    for argument in sys.argv[1:]:
        case, _, points = argument.partition("=")
        t, x, devices, joined, free = read(case, points or f"{DATA}/cases/{case}.ngspice")
        x = np.hstack([x, np.zeros((len(t), 1))])
        print(f"{case}: {free.sum()} nodes, {len(devices)} transistors, {len(t) - 1} steps")
        for tau in (1e-3, 1e-4, 1e-5):
            level = levels(t, x, tau)
            alone = level.copy()
            level[:, ~free] = LEVELS                           # what a source holds is known everywhere
            device = level[:, devices].min(2)
            row = level.copy()
            for a, b in ((p, q) for p in range(4) for q in range(4) if p != q):
                np.minimum.at(row.T, devices[:, a], level.T[devices[:, b]])
            for a, b in ((0, 1), (1, 0)):
                if len(joined): np.minimum.at(row.T, joined[:, a], level.T[joined[:, b]])
            share = lambda l: cost[l].mean()
            tried = lambda l: np.select([l == j for j in range(LEVELS + 1)], [cost[j:].sum() for j in range(LEVELS + 1)]).mean()
            def followed(l):
                span, n = 1 << LEVELS, len(l) >> LEVELS
                start = np.minimum(np.vstack([l[:1], l[span - 1:-1:span][:n - 1]]) + 1, LEVELS)       # a block's first try
                start = np.repeat(start, span, axis=0)
                below = np.concatenate([[0], np.cumsum(cost)])
                used = np.minimum(l, start)
                return (below[start + 1] - below[used]).mean()
            span, n = 1 << LEVELS, len(level) >> LEVELS
            ends = x[np.arange(0, 2 * n + 1) * (span // 2)]
            bend = np.abs(ends[0:-2:2] - 2 * ends[1::2] + ends[2::2])
            bend[:, ~free] = 0
            named = np.clip(LEVELS - np.ceil(np.log(np.maximum(bend / (4 * tau), 1e-9)) / np.log(8)), 0, LEVELS).astype(int)
            of_device = named[:, devices].min(2)
            of_row = named.copy()
            for a, b in ((p, q) for p in range(4) for q in range(4) if p != q): np.minimum.at(of_row.T, devices[:, a], named.T[devices[:, b]])
            for a, b in ((0, 1), (1, 0)):
                if len(joined): np.minimum.at(of_row.T, joined[:, a], named.T[joined[:, b]])
            def told(l, start):
                start = np.repeat(start, span, axis=0)
                below = np.concatenate([[0], np.cumsum(cost)])
                used = np.minimum(l, start)
                return (np.where(start < LEVELS, cost[LEVELS], 0) + below[start + 1] - below[used]).mean(), (l < start).mean()
            (rows_told, rows_missed), (told_devices, missed) = told(row[:, free], of_row[:, free]), told(device, of_device)
            print(f"  tau {1e3 * tau:5.2f} mV: points a node alone {share(alone[:, free]):.3f}; rows {share(row[:, free]):.3f}, transistors {share(device):.3f} of today's; tried from the top {tried(row[:, free]):.3f}, {tried(device):.3f}; followed {followed(row[:, free]):.3f}, {followed(device):.3f}; told {rows_told:.3f}, {told_devices:.3f}, missed {rows_missed:.0%}, {missed:.0%}; "
                  f"in stretches of 1, 2, 4, 8, 16, 32 steps, transistors: " + " ".join(f"{(device == j).mean():.0%}" for j in range(LEVELS + 1)), flush=True)


main()
