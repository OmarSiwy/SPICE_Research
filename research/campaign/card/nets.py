#!/usr/bin/env python3
"""What the blocks of `net` and `block` are in a real layout: components joined by resistors, then also by channels.

    python3 -I nets.py <design file> ...      (.design of c-matrix's designs.py; our own arrays, read as numbers)
"""
import os, sys
import numpy as np
from scipy.sparse import coo_matrix
from scipy.sparse.csgraph import connected_components


def read(path):
    with open(path, "rb") as f:
        n, r, c, m = np.fromfile(f, np.int64, 4)
        take = lambda k, t: np.fromfile(f, t, k)
        types = take(n, np.int32)
        R = take(r, np.int32), take(r, np.int32), take(r, np.float64)
        C = take(c, np.int32), take(c, np.int32), take(c, np.float64), take(c, np.int32)
        M = [take(m, np.int32) for _ in range(4)] + [take(m, np.float64), take(m, np.int32)]
    return n, types, R, C, M


for path in sys.argv[1:]:
    n, types, R, C, M = read(path)
    print(f"{os.path.basename(path)}: {n} unknowns, {len(R[0])} R, {len(C[0])} C, {len(M[0])} transistors")
    d, g, s, b = M[:4]
    for name, pairs in (("resistors", [(R[0], R[1])]), ("resistors and channels", [(R[0], R[1]), (d, s)])):
        i, j = np.concatenate([p[0] for p in pairs]), np.concatenate([p[1] for p in pairs])
        keep = (i >= 0) & (j >= 0)
        count, label = connected_components(coo_matrix((np.ones(keep.sum()), (i[keep], j[keep])), (n, n)), False)
        size = np.sort(np.bincount(label))[::-1]
        within = [int(size[size <= k].sum() * 100 / n) for k in (8, 32, 128, 512)]
        print(f"   {name:24} {count} blocks, largest {size[:6].tolist()}, unknowns in blocks of at most 8, 32, 128, 512: {within} %")
        if name == "resistors":
            devices_on = np.bincount(label[np.concatenate([d, s])[np.concatenate([d, s]) >= 0]], minlength=count)
            top = np.argsort(np.bincount(label))[::-1][:3]
            print(f"   {'':24} drains and sources on the three largest: {devices_on[top].tolist()}")
