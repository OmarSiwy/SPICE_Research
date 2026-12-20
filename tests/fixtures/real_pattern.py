#!/usr/bin/env python3
"""The Jacobian pattern of a real sky130 design, from round 4's element lists, as a fixture.

Reads round 4 `bigdesigns` `ckt_<name>.pkl` (built by `build_big.py` from efabless caravel's
sign-off SPEF and DEF and the sky130_fd_sc_hd cells, all Apache-2.0; see docs/PROVENANCE.md)
and writes `<name>.pattern`: little-endian u32 words n, nnz, then the n + 1 column starts
and the nnz rows of the pattern of G + C, the union of every resistor's and capacitor's
two-terminal stamp (coupling capacitors included), every transistor's drain and source rows
against its gate, drain and source columns and its four capacitances, and the full diagonal.
Values are not written: only the structure is real. Run with `python3 -I`:

    python3 -I tests/fixtures/real_pattern.py gpio_control_block \\
        /home/claude/work/r4/bigdesigns/ckt_gpio_control_block.pkl tests/fixtures/gpio_control_block.pattern
"""
import pickle
import sys

import numpy as np
import scipy.sparse as sp


def main(name, source, destination):
    design = pickle.load(open(source, "rb"))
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
    drain, gate, source_, bulk = (np.asarray(a, np.int64) for a in design["m"][:4])
    for r, c in ((drain, gate), (drain, drain), (drain, source_), (source_, gate), (source_, drain), (source_, source_)):
        kept = (r >= 0) & (c >= 0)
        rows.append(r[kept])
        columns.append(c[kept])
    for x, y in ((gate, source_), (gate, drain), (gate, bulk), (drain, bulk), (source_, bulk)):
        pair(x, y)
    r = np.concatenate(rows + [np.arange(n)])
    c = np.concatenate(columns + [np.arange(n)])
    matrix = sp.coo_matrix((np.ones(r.size), (r, c)), shape=(n, n)).tocsc()
    matrix.sum_duplicates()
    matrix.sort_indices()
    with open(destination, "wb") as out:
        np.asarray([n, matrix.nnz], "<u4").tofile(out)
        matrix.indptr.astype("<u4").tofile(out)
        matrix.indices.astype("<u4").tofile(out)
    print(name, n, matrix.nnz)


if __name__ == "__main__":
    main(*sys.argv[1:4])
