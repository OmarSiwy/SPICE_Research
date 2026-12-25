#!/usr/bin/env python3
"""Two runs' watched nodes against each other: apart.py <answers> <answers of today>. Steps, rounds and the farthest point, by linear interpolation where the grids differ."""
import sys
import numpy as np

def read(path):
    rows, head = [], ""
    for line in open(path):
        if line.startswith("row "): rows.append([float(x) for x in line.split()[1:]])
        elif line.startswith("steps "): head = " ".join(line.split())
    return np.array(rows), head

(a, said), (b, _) = read(sys.argv[1]), read(sys.argv[2])
same = a.shape == b.shape and np.array_equal(a[:, 0], b[:, 0])
other = b[:, 1:] if same else np.stack([np.interp(a[:, 0], b[:, 0], b[:, k]) for k in range(1, b.shape[1])], 1)
far = np.abs(a[:, 1:] - other)
row, column = np.unravel_index(far.argmax(), far.shape)
print(f"{said}; {'the same times' if same else 'OTHER times'}; farthest {far.max():.2e} at {a[row, 0]:.3e} s, column {column + 1}")
