#!/usr/bin/env python3
"""Start, least and most of some nodes of a case: `waves.py <case> <node> ...`; a look, not a measurement."""
import os
import sys

import numpy as np

base = os.path.join(os.environ["TESTBED_DATA"], "cases", sys.argv[1])
names = [l.split()[1] for l in open(base + ".txt") if l.startswith("node")]
with open(base + ".fine", "rb") as file:
    rows, columns = np.fromfile(file, np.int64, 2)
    table = np.fromfile(file).reshape(rows, columns + 1)
for name in sys.argv[2:] or names:
    v = table[:, names.index(name) + 1]
    print(f"{name:10s} {v[0]:9.5f} {v.min():9.5f} {v.max():9.5f}")
