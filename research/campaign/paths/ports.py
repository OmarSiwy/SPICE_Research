#!/usr/bin/env python3
"""How small a layout gets when only the nodes a transistor touches are kept (cF08, r5t-C9, lin-port-reduction, r3-port).

    python3 -I ports.py <design file> ...       (../card/nets.py says what they hold)

A held dense matrix over the kept nodes stands for the whole linear network at one step length. Its bytes in f32, and the
time to read it once at the card's copy rate (r4 gpu, T3: H100 2.95 TB/s of traffic).
"""
import os
import sys

import numpy as np

for path in sys.argv[1:]:
    with open(path, "rb") as f:
        n, r, c, m = np.fromfile(f, np.int64, 4)
        np.fromfile(f, np.int32, n + 2 * r)
        np.fromfile(f, np.float64, r)
        np.fromfile(f, np.int32, 2 * c)
        np.fromfile(f, np.float64, c)
        np.fromfile(f, np.int32, c)
        ends = np.fromfile(f, np.int32, 4 * m).reshape(4, m)
    kept = len(np.unique(ends[ends >= 0]))
    line = f"{os.path.basename(path):28} {n:7} unknowns, {kept:7} touch a transistor ({100 * kept / n:4.1f}%)"
    for what, size in (("whole", n), ("kept", kept)):
        line += f"; {what} {4e-9 * size * size:7.2f} GB, {4 * size * size / 2.95e6 / 1e3:7.3f} ms"
    print(line)
