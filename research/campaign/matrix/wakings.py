#!/usr/bin/env python3
"""Why a transistor is evaluated: the wakings of candidate A's program by cause, each a bound on what its removal could save.

    testbed tran <case> ideas=a-wires factor=held census=<c> waveform=<w>;  python3 -I wakings.py <deck.txt> <c> <w> [supply volts]

A net *swings* in a step when the step falls into one of its transitions: a run between two turning points at least `S` of
the supply apart, read between the rails, and in it for its rise time: from the last moment before the middle at which it had gone
under 10% of the way to the first one after with over 90%. (Until 23 Dec it began at the turning point itself: a small undershoot made the whole quiet stretch
before an edge a swing, and the floors came out too high.) What a transistor's own gate and drain (or a source on
no supply) do is its own switching; the rest reaches it by coupling or through the supply.
"""
import collections
import sys

import numpy as np

deck, census, wave = sys.argv[1:4]
VDD = float(sys.argv[4]) if len(sys.argv) > 4 else 1.2
nodes, devices, up = ["0"], [], {}


def root(a):
    while up.setdefault(a, a) != a:
        up[a] = a = up[up[a]]
    return a


driven = []
for line in open(deck):
    w = line.split()
    if not w:
        continue
    if w[0] == "node":
        nodes.append(w[1])
    elif w[0] == "r":
        up[root(w[1])] = root(w[2])
    elif w[0] == "m":
        devices.append((w[1], *w[2:6]))
    elif w[0] == "vdc" and not w[1].startswith("in"):       # an input held still is no supply
        driven += w[1:3]
place = {n: i for i, n in enumerate(nodes)}
rails = {root(n) for n in driven + ["0"]}
supply = np.array([root(n) in rails for n in nodes])
pins = np.array([[place[n] for n in d[1:]] for d in devices])      # d g s b
with open(wave, "rb") as f:
    rows, columns = np.fromfile(f, np.int64, 2)
    x = np.fromfile(f, np.float64).reshape(rows, columns + 1)
t, v = x[:, 0], np.column_stack([np.zeros(rows), x[:, 1:]])
if v.shape[1] != len(nodes):
    raise SystemExit(f"{v.shape[1]} columns, {len(nodes)} nodes")
kind = np.dtype([("time", "f8"), ("iteration", "i4"), ("device", "i4"), ("moved", "f4", 3), ("used", "f4", 3), ("travelled", "f4"), ("reason", "i4")])
w = np.fromfile(census, kind)
steps = rows - 1
at = np.searchsorted(t, w["time"] * (1 - 1e-9))
print(f"{deck.split('/')[-1]}: {len(devices)} transistors, {steps} steps, {len(w)} evaluations, {len(w) / len(devices) / steps:.2f} a transistor and step; supply nets hold {supply.sum()} of {len(nodes)} nodes")


def swinging(S):
    """[step, node]: is the node in a transition during step k (from t[k-1] to t[k])?"""
    out = np.zeros((rows, len(nodes)), bool)
    for n in np.flatnonzero(np.ptp(np.clip(v, 0, VDD), axis=0) >= S):
        s = np.clip(v[:, n], 0, VDD)
        turns, low, high, way = [0], 0, 0, 0
        for k in range(1, rows):
            if s[k] > s[high]: high = k
            if s[k] < s[low]: low = k
            if way >= 0 and s[high] - s[k] >= S:
                turns.append(high); way, low = -1, k
                high = k
            elif way <= 0 and s[k] - s[low] >= S:
                turns.append(low); way, high = 1, k
                low = k
        turns.append(high if way > 0 else low)
        for a, b in zip(turns, turns[1:]):
            if b <= a or abs(s[b] - s[a]) < S: continue
            part = (s[a:b + 1] - s[a]) / (s[b] - s[a])
            middle = np.flatnonzero(part >= .5)[0]
            low_, high_ = np.flatnonzero(part[:middle + 1] <= .1), np.flatnonzero(part[middle:] >= .9)
            out[a + low_[-1] + 1:a + middle + high_[0] + 1, n] = True
    return out


most = w["moved"].max(1)
reason = w["reason"]
print("rules that sent it out (a waking may have several): " + ", ".join(f"{name} {np.mean((reason & bit) > 0):.1%}" for name, bit in (("Vds changed sign", 1), ("over 20 mV", 2), ("curvature unknown or measured too far off", 4), ("over its budget", 8))))
only = lambda bit: np.mean((reason & 15) == bit)
print(f"  alone: over 20 mV {only(2) + only(6) + only(10) + only(14):.1%} (with or without others), curvature alone {only(4):.1%}, budget alone {only(8):.1%}, curvature and budget {only(12):.1%}")
print("move of the terminal that moved most: " + ", ".join(f"{a} {np.mean((most > lo) & (most <= hi)):.1%}" for a, lo, hi in (("under 0.1 mV", -1, 1e-4), ("0.1 to 1", 1e-4, 1e-3), ("1 to 5", 1e-3, 5e-3), ("5 to 20", 5e-3, .02), ("20 to 100", .02, .1), ("over 100", .1, 99))))
print("iteration: " + ", ".join(f"{k + 1}: {np.mean(w['iteration'] == k):.1%}" for k in range(5)))
budget = (reason & 7) == 0
if budget.any():
    k = w["used"][budget].argmax(1)
    worst = (reason[budget] >> (4 + 3 * k)) & 7
    names = ("Id", "Ig", "Ib", "Is", "Qd", "Qg", "Qb", "Qs")
    c = collections.Counter(zip(k, worst))
    print("by budget alone, the direction and the row that broke it: " + ", ".join(f"{'dgb'[a]} by {names[b]} {n / len(w):.1%}" for (a, b), n in c.most_common(8)))
move = np.abs(np.diff(v, axis=0, prepend=v[:1]))                 # what each node did in each step
tiny = (w["iteration"] >= 1) & (most < 1e-3 * VDD)
d, g, s, b = (pins[w["device"], k] for k in range(4))
rail = np.maximum(move[at, s] * supply[s], move[at, b] * supply[b])
rail = np.maximum(rail, move[at, d] * supply[d])
signal = np.maximum.reduce([move[at, n] * ~supply[n] for n in (d, g, s)])
for S in (.05, .1, .2):
    q = swinging(S * VDD)
    own = q[at, d] | q[at, g] | (q[at, s] & ~supply[s])
    parts = [("own switching, first iteration", own & ~tiny & (w["iteration"] == 0)), ("own switching, later iterations", own & ~tiny & (w["iteration"] > 0)),
             ("later iteration, moved under 1 of Newton's tests", tiny),
             ("coupling", ~own & ~tiny & (signal >= rail)), ("the supply's ripple", ~own & ~tiny & (signal < rail)),
             ("step length or order", np.zeros(len(w), bool)), ("the convergence test", np.zeros(len(w), bool))]
    swing = q[1:, pins[:, 0]] | q[1:, pins[:, 1]]
    source = swing | (q[1:, pins[:, 2]] & ~supply[pins[:, 2]])
    floor = int(swing.sum())
    print(f"swing = {S:.0%} of the supply: " + "; ".join(f"{name} {m.sum()} ({m.mean():.1%})" for name, m in parts))
    print(f"  floor, once a step while its own gate or drain swings: {floor} ({floor / len(w):.2f} of today's; {floor / len(devices) / steps:.2f} a transistor and step; {int(source.sum())} with a source on no supply); at 100 ns {floor * 1e-4:.1f} ms, at 250 ns {floor * 2.5e-4:.1f} ms")
    ever = q[1:].any(0)
    print(f"  nets that swing at all: {ever[~supply].sum()} of {(~supply).sum()}; transistors with no own swing in the run: {np.sum(~swing.any(0))}; swinging transistors a step, mean {swing.sum(1).mean():.0f}, least {swing.sum(1).min()}, most {swing.sum(1).max()}")
by_step = np.bincount(at, minlength=rows)[1:]
print(f"evaluations a step: least {by_step.min()}, median {int(np.median(by_step))}, most {by_step.max()}")
