#!/usr/bin/env python3
"""Round 4's sky130 designs as Jacobian patterns, for the ordering comparison.

Reads round 4 `bigdesigns` `ckt_<name>.pkl` (built by its `build_big.py` from efabless caravel's
sign-off SPEF and DEF and the sky130_fd_sc_hd cells, all Apache-2.0) through an unpickler that
admits numpy's array reconstruction and nothing else, and writes `<name>.pattern` as
`tests/fixtures/real_pattern.py` does: little-endian u32 words n, nnz, the n + 1 column starts
and the nnz rows of the pattern of G + C (every resistor and capacitor, coupling capacitors
included, every transistor's stamps and the full diagonal). Run with `python3 -I`:

    python3 -I research/ordering/patterns.py <round-4 bigdesigns dir> <out dir> <name>...
"""
import pickle
import sys

import numpy as np
import scipy.sparse as sp

ADMITTED = {("numpy._core.multiarray", "_reconstruct"), ("numpy", "ndarray"), ("numpy", "dtype"),
            ("numpy.core.multiarray", "_reconstruct")}


class ArraysOnly(pickle.Unpickler):
    """An unpickler that refuses every global but numpy's array reconstruction."""

    def find_class(self, module, name):
        if (module, name) not in ADMITTED:
            raise pickle.UnpicklingError(f"refused global {module}.{name}")
        return super().find_class(module, name)


def pattern_of(design):
    n = design["types"].size
    rows, columns = [], []

    def pair(i, j):
        i = np.asarray(i, np.int64)
        j = np.asarray(j, np.int64)
        for a, b in ((i, i), (j, j), (i, j), (j, i)):
            kept = (a >= 0) & (b >= 0)
            rows.append(a[kept])
            columns.append(b[kept])

    pair(*design["r"][:2])
    pair(*design["c"][:2])
    drain, gate, source, bulk = (np.asarray(a, np.int64) for a in design["m"][:4])
    for r, c in ((drain, gate), (drain, drain), (drain, source), (source, gate), (source, drain), (source, source)):
        kept = (r >= 0) & (c >= 0)
        rows.append(r[kept])
        columns.append(c[kept])
    for x, y in ((gate, source), (gate, drain), (gate, bulk), (drain, bulk), (source, bulk)):
        pair(x, y)
    r = np.concatenate(rows + [np.arange(n)])
    c = np.concatenate(columns + [np.arange(n)])
    matrix = sp.coo_matrix((np.ones(r.size), (r, c)), shape=(n, n)).tocsc()
    matrix.sum_duplicates()
    matrix.sort_indices()
    return n, matrix


def main(source, destination, names):
    for name in names:
        with open(f"{source}/ckt_{name}.pkl", "rb") as file:
            design = ArraysOnly(file).load()
        n, matrix = pattern_of(design)
        with open(f"{destination}/{name}.pattern", "wb") as out:
            np.asarray([n, matrix.nnz], "<u4").tofile(out)
            matrix.indptr.astype("<u4").tofile(out)
            matrix.indices.astype("<u4").tofile(out)
        print(name, n, matrix.nnz, flush=True)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2], sys.argv[3:])
