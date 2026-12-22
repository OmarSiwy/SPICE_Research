#!/usr/bin/env python3
"""A layout's loop on a card with one held matrix a shift, applied as a thinned inverse: priced from bytes, launches, set-up.

    python3 price_layout.py <case text> <W> <rounds> <evaluations a device> <applications> <form> <entries> <shifts> <batches> <levels>
f32 as an eleventh word: the held matrix and its products in single precision.
form: chain (step after step), s2..s16 (stretches), alone (no time), para (all steps at once, complex, two transforms in time)
entries: of one thinned Y in Y' D^-1 Y. shifts: matrices made a run. batches: rounds in which some are made. levels: of
blocks of columns of the factor. The supply meshes are inside the held matrix.

Measured: launches, waits, evaluation (run 1), copy rate (r4 gpu T3). Everything else is counted from this list of kernels:
  a round, 27 launches and 3 waits as in loop.cu, bytes a device and step as counted there (bytes.py), wires added
  an application: chain and stretches: per step of the longest stretch two launches (Y with the step before, D^-1 Y'); para:
  transform, Y, Y', transform back. Then the product with the window's own matrices, time, two passes of Gram-Schmidt (6
  launches) and a wait
  set-up: a batch makes its matrices together, `levels` times 3 launches for L and `levels` times 2 for Y; no other cost
Not measured: scattered reads (priced at 4 times their bytes in the second line), any of these kernels.
"""
import sys
import numpy as np
path, W, rounds, evals, applied, form, entries, shifts, batches, levels = sys.argv[1], *[f(x) for f, x in zip((int, int, float, int, str, int, int, int, int), sys.argv[2:12])]
name, fixed, D, R, C, pairs = {"0": 0}, set(), 0, 0, 0, set()
for line in open(path):
    w = line.split()
    if not w: continue
    if w[0] == "node": name[w[1]] = len(name)
    elif w[0] in ("vdc", "vpulse"): fixed.add(name[w[1]])
    elif w[0] in ("r", "c"): R += w[0] == "r"; C += w[0] == "c"; a, b = name[w[1]], name[w[2]]; pairs |= {(a, b), (b, a)}
    elif w[0] == "m": D += 1; t = [name[x] for x in w[2:6]]; pairs |= {(a, b) for a in t for b in t}
free = lambda x: x and x not in fixed
n = sum(1 for x in name.values() if free(x)); E = sum(1 for a, b in pairs if a != b and free(a) and free(b)) + n
w, j = evals / rounds, applied / rounds; value = 16 if form == "para" else 4 if len(sys.argv) > 12 and sys.argv[12] == "f32" else 8
#                    in order, scattered: bytes
a_round = np.array([D * (96 + 304 + 168 + 344 + 90) + E * 16 + n * (24 + 64 + 8 * j + 16 + 8) + C * 80, D * (32 + 32 + 32 + 64 + 24) + D * 13 * 8 + D * 4 * 40 + n * 48 + (R + C) * 64]) * w
inverse = np.array([2 * entries * (value + 4), 2 * entries * value + n * 40]) * w
if form == "para": inverse += np.array([2 * n * (w * 8 + 16), 0]) * w
rest = np.array([E * 16 + n * 56 + n * 2 * ((j + 1) / 2 * 24 + 16), E * 8]) * w
length = {"chain": w, "alone": 1, "para": 0}.get(form) if form[0] != "s" else min(w, int(form[1:]))
kernels = (4 if form == "para" else 2 * length) + 6
made = np.array([shifts * entries * 3 * value * 4, 0])
print(f"{n} unknowns, {D} transistors, {E} entries; window {w:.1f} steps; {kernels:.0f} launches an application; an application moves {(inverse + rest).sum() / 1e6:.1f} MB, a round {a_round.sum() / 1e6:.0f} MB")
for card, copy, launch, wait, x, y in (("H100", 2.95e6, 3.33, 6.9, (1, 4096, 16384, 65536, 163840, 327680), (24.5, 26.5, 26.8, 45.9, 91.0, 163.4)), ("A100", 1.65e6, 3.95, 5.9, (1, 4096, 16384, 65536, 163840, 327680), (27.2, 29.5, 32.8, 73.6, 149.5, 276.0))):
    ev = rounds * np.interp(D * w, x, y); launches = rounds * (27 * launch + 3 * wait); each = kernels * launch + wait; setup = batches * levels * 5 * launch
    for label, k in (("as laid out", (1, 1)), ("scattered x4", (1, 4))):
        b = [float((m * np.array(k)).sum()) / copy for m in (a_round, inverse + rest, made)]
        total = ev + launches + rounds * b[0] + applied * (each + b[1]) + setup + b[2]
        print(f"{card} {label:12}: evaluation {ev / 1e3:4.1f}, rounds {(launches + rounds * b[0]) / 1e3:4.1f}, applications {applied * (each + b[1]) / 1e3:5.1f} ({each + b[1]:.0f} us each), set-up {(setup + b[2]) / 1e3:5.1f}; ALL {total / 1e3:6.1f} ms")
