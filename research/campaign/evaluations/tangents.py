#!/usr/bin/env python3
"""ES15-Tan: 20 derivatives of a ring's period moved along the transient (mismatch.cpp), against differences of whole runs:
are they right, and what do they cost beside the run? Times count only under timed.sh.
Line: 20 derivatives for more than one more run, or off by over 1e-4 of the largest.
The differences take 1e-6: over a step of 1e-5 two of 64 samples were off by up to 2.7e-3, because the period is read along the
lines between time points and has a corner where a crossing passes one; the error falls with the step, so it was the oracle's."""
import ctypes
import os
import time

import numpy as np

lib = ctypes.CDLL(os.path.join(os.environ["TESTBED_DATA"], "build", "libmismatch.so"))
P = ctypes.POINTER(ctypes.c_double)
at = lambda x: x.ctypes.data_as(P)
n, d = 64, 20
p = np.random.default_rng(3).standard_normal((n, d)) * np.tile([.0075, .015], 10)
y, g = np.zeros(n), np.zeros((n, d))
best = [1e9, 1e9]
for _ in range(5):
    t0 = time.perf_counter()
    lib.ring(ctypes.c_long(n), at(p), at(y), None)
    t1 = time.perf_counter()
    lib.ring(ctypes.c_long(n), at(p), at(y), at(g))
    best = [min(best[0], t1 - t0), min(best[1], time.perf_counter() - t1)]
worst = 0
for k in range(d):
    q = p.copy()
    z = [np.zeros(n), np.zeros(n)]
    for s, out in zip((1, -1), z):
        q[:, k] = p[:, k] + s * 1e-6
        lib.ring(ctypes.c_long(n), at(q), at(out), None)
    worst = max(worst, np.abs((z[0] - z[1]) / 2e-6 - g[:, k]).max())
print(f"ring, 10 transistors, 20 parameters: a run {best[0] / n * 1e3:.3f} ms, with its 20 tangents {best[1] / n * 1e3:.3f} ms ({best[1] / best[0]:.2f}x); by differences at least 21 runs. Off by {worst / np.abs(g).max():.1e} of the largest")
