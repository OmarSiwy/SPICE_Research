#!/usr/bin/env python3
"""What one held matrix of a layout costs to make on a card: supernodes, levels and products of its symmetric factor.

    python3 setup_levels.py <case text> [order file]      pattern: wires, capacitors, channels, as cg-couple's pencil
Orders: scipy's minimum degree on A'+A (COLAMD on the symmetrised pattern) and, if given, a file of int32 (METIS).
"""
import sys
import numpy as np, scipy.sparse as sp
from scipy.sparse.linalg import splu
lines = [l.split() for l in open(sys.argv[1])]
name = {}; fixed = set()
for w in lines:
    if w[0] == "node": name[w[1]] = len(name) + 1
name["0"] = 0
for w in lines:
    if w[0] in ("vdc", "vpulse"): fixed.add(name[w[1]])
free = [i for i in range(1, len(name)) if i not in fixed]; at = {n: k for k, n in enumerate(free)}; n = len(free); pairs = []
for w in lines:
    if w[0] in ("r", "c"): pairs.append((name[w[1]], name[w[2]]))
    if w[0] == "m": t = [name[x] for x in w[2:6]]; pairs += [(a, b) for i, a in enumerate(t) for b in t[i + 1:]]
e = [(at[a], at[b]) for a, b in pairs if a in at and b in at and a != b]
i, j = map(np.array, zip(*e)); A = sp.coo_matrix((np.ones(2 * len(i)), (np.r_[i, j], np.r_[j, i])), (n, n)).tocsr(); A.data[:] = -1; A = A + sp.diags(np.asarray(-A.sum(axis=1)).ravel() + 1)
def symbolic(order):
    place = np.empty(n, int); place[order] = np.arange(n); B = A[order][:, order].tocsr(); row = [None] * n; children = [[] for _ in range(n)]; parent = np.full(n, -1)
    for k in range(n):
        s = set(int(c) for c in B.indices[B.indptr[k]:B.indptr[k + 1]] if c > k)
        for c in children[k]: s |= row[c]
        s.discard(k); row[k] = s
        if s: parent[k] = min(s); children[parent[k]].append(k)
    count = np.array([len(s) for s in row]); return parent, count, children
def report(label, order):
    parent, count, children = symbolic(order); head = np.arange(n)
    for k in range(n):                                       # a column joins its only child's block when the patterns nest
        c = [x for x in children[k] if count[x] == count[k] + 1]
        if len(children[k]) == 1 and c: head[k] = head[c[0]]
    width = np.bincount(head, minlength=n); blocks = np.flatnonzero(width); level = np.zeros(n, int)
    for k in range(n):
        if parent[k] >= 0 and head[parent[k]] != head[k]: level[head[parent[k]]] = max(level[head[parent[k]]], level[head[k]] + 1)
    print(f"{label}: {int(count.sum())} entries of L, {(count.astype(float) ** 2).sum() / 2:.2e} products a symmetric factor, {len(blocks)} blocks of columns, widest {width.max()}, {level[blocks].max() + 1} levels of blocks, largest front {int((width[blocks] + count[blocks]).max())}")
report("minimum degree", splu(A.tocsc(), permc_spec="MMD_AT_PLUS_A", options=dict(SymmetricMode=True), diag_pivot_thresh=0).perm_c.argsort())
if len(sys.argv) > 2: report("METIS", np.fromfile(sys.argv[2], np.int32))
