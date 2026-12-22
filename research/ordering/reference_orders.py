#!/usr/bin/env python3
"""The reference orders of the ordering comparison, on the patterns `patterns.py` writes.

For each `<name>.pattern` (u32 words n, nnz, column starts, rows) it writes `<name>.metis.order`,
METIS 5's multilevel nested dissection (`pymetis.nested_dissection`, default options, as round 4
`bigdesigns/lib.py` `nd_perm` called it), and `<name>.amd.order`, approximate minimum degree
(`cvxopt.amd`, round 4's `exact_stats` baseline), each as n little-endian u32 words, the vertex
eliminated at each step, and prints each order's wall time in seconds. Both run on the graph of
A + A^T without the diagonal. pymetis and cvxopt are this research script's own dependencies,
never the core's. Run with `python3 -I`:

    python3 -I research/ordering/reference_orders.py <pattern dir> <name>...
"""
import sys
import time

import numpy as np
import scipy.sparse as sp
import pymetis
from cvxopt import amd, spmatrix, matrix


def read(path):
    words = np.fromfile(path, "<u4")
    n, nnz = int(words[0]), int(words[1])
    starts = words[2:n + 3].astype(np.int64)
    rows = words[n + 3:n + 3 + nnz].astype(np.int64)
    assert starts[-1] == nnz
    return sp.csc_matrix((np.ones(nnz), rows, starts), shape=(n, n))


def main(directory, names):
    for name in names:
        a = read(f"{directory}/{name}.pattern")
        n = a.shape[0]
        s = (a + a.T).tocsr()
        s.setdiag(0)
        s.eliminate_zeros()
        s.sort_indices()
        xadj = s.indptr.astype(np.int64)
        adjncy = s.indices.astype(np.int64)
        start = time.perf_counter()
        perm, _ = pymetis.nested_dissection(adjacency=pymetis.CSRAdjacency(xadj, adjncy))
        metis_seconds = time.perf_counter() - start
        perm = np.asarray(perm, np.int64)
        assert np.array_equal(np.sort(perm), np.arange(n))
        perm.astype("<u4").tofile(f"{directory}/{name}.metis.order")
        lower = sp.tril((s + sp.identity(n)).tocsc()).tocoo()
        start = time.perf_counter()
        order = np.array(amd.order(spmatrix(matrix(np.ones(lower.nnz)), matrix(lower.row.astype(np.int64)),
                                            matrix(lower.col.astype(np.int64)), (n, n)))).ravel().astype(np.int64)
        amd_seconds = time.perf_counter() - start
        assert np.array_equal(np.sort(order), np.arange(n))
        order.astype("<u4").tofile(f"{directory}/{name}.amd.order")
        print(f"{name}\t{n}\tmetis {metis_seconds:.3f} s\tamd {amd_seconds:.3f} s", flush=True)


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2:])
