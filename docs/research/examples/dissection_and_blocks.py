#!/usr/bin/env python3
"""Ordering for fill and for depth, and the solve form that shortens the triangular sweep. Counts multiply-adds and
dependent levels under the natural order, minimum degree and nested dissection; then inverts amalgamated pivot blocks
so that a sweep takes one dense product a block level instead of one step a column.
Topic: ../07-large-and-post-layout.md   Source: ../sources/r4/bigdesigns/REPORT.md (sections 2 and 4.1)
Run:   python3 dissection_and_blocks.py           (numpy only)
Checks: the admission rule picks the cheaper order by counts; the block solve equals the column solve.
"""
import numpy as np

def grid(m):
    n = m * m; A = 4.5 * np.eye(n)
    for i in range(n):
        for j in ([i + 1] if (i + 1) % m else []) + ([i + m] if i + m < n else []): A[i, j] = A[j, i] = -1
    return A

def minimum_degree(S):
    near = [set(np.flatnonzero(r)) - {i} for i, r in enumerate(S)]; left, out = set(range(len(S))), []
    while left:
        i = min(left, key=lambda i: (len(near[i]), i)); left.discard(i); out.append(i)
        for j in near[i]: near[j] |= near[i]; near[j] -= {i, j}
    return out

def dissect(rows, columns, m):
    """Geometric nested dissection: halves first, the separator line last. A general graph needs METIS's bisection."""
    if min(len(rows), len(columns)) <= 2: return [r * m + c for r in rows for c in columns]
    if len(columns) >= len(rows):
        h = len(columns) // 2
        return dissect(rows, columns[:h], m) + dissect(rows, columns[h + 1:], m) + [r * m + columns[h] for r in rows]
    h = len(rows) // 2
    return dissect(rows[:h], columns, m) + dissect(rows[h + 1:], columns, m) + [rows[h] * m + c for c in columns]

def cholesky(A):
    L = np.linalg.cholesky(A); return np.where(np.abs(L) > 1e-300, L, 0)

def structure(A):
    n = len(A); S = A != 0
    for k in range(n): b = k + 1 + np.flatnonzero(S[k + 1:, k]); S[np.ix_(b, b)] = True
    S = np.tril(S); parent = np.array([k + 1 + np.flatnonzero(S[k + 1:, k])[0] if S[k + 1:, k].any() else -1 for k in range(n)])
    level = np.zeros(n, int)
    for k in range(n):
        if parent[k] >= 0: level[parent[k]] = max(level[parent[k]], level[k] + 1)
    below = S.sum(0) - 1
    return S, parent, int((below ** 2).sum()), int(level.max() + 1)

def blocks(S, parent, widest):
    """Going up the elimination tree, a block takes in the column before it while it stays within `widest` columns."""
    starts = [0]
    for k in range(1, len(S)):
        if parent[k - 1] != k or k - starts[-1] >= widest: starts.append(k)
    return list(zip(starts, starts[1:] + [len(S)]))

m = 21; A = grid(m); n = len(A); b = np.random.default_rng(0).normal(size=n); counts = {}
for name, p in (("natural", range(n)), ("minimum degree", minimum_degree(A != 0)), ("dissection", dissect(range(m), range(m), m))):
    p = np.array(p); S, parent, pairs, depth = structure(A[np.ix_(p, p)]); counts[name] = (pairs, depth, p, S, parent)
    print(f"{name:15s} pairs {pairs:7d}  nnz(L) {S.sum():6d}  depth {depth:3d} columns")
admitted = min(("minimum degree", "dissection"), key=lambda k: counts[k][0])
print(f"on the host the cheaper by pairs is taken: {admitted}; where depth binds (a card), dissection")
assert counts["dissection"][1] < counts["minimum degree"][1]

pairs, depth, p, S, parent = counts["dissection"]; L = cholesky(A[np.ix_(p, p)]); x_column = np.linalg.solve(L, b[p])
for widest in (4, 16, 64):
    cut = blocks(S, parent, widest); level = np.zeros(len(cut), int); owner = np.repeat(np.arange(len(cut)), [e - s for s, e in cut])
    y = b[p].copy(); entries = 0
    for i, (s, e) in enumerate(cut):
        reads = np.flatnonzero(S[s:e, :s].any(0)); level[i] = 1 + max(level[owner[reads]], default=0)
        inverse = np.linalg.inv(L[s:e, s:e])                             # once a factor; a solve is then one product
        y[s:e] = inverse @ (y[s:e] - L[s:e, reads] @ y[reads])
        rows = e + np.flatnonzero(S[e:, s:e].any(1)); entries += (e - s) * (e - s + 1) // 2 + (e - s) * len(rows)
    assert np.abs(y - x_column).max() < 1e-12
    print(f"inverted blocks of at most {widest:2d} columns: {level.max():3d} levels a sweep, entries {entries / S.sum():.2f} of nnz(L)")
