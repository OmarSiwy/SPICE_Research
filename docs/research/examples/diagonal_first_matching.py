#!/usr/bin/env python3
"""The zero-free diagonal by shortest augmenting paths, so that the factor's cost does not follow the node numbers.
A voltage source's branch row has no diagonal. A depth-first path from it wanders through the mesh and pushes every node
it passes off the diagonal; the shortest path moves two columns, and A + A^T stays the mesh's own graph.
Topic: ../06-linear-solver.md   Source: ../sources/r5/check/REPORT.md (section 2), ../../DECISIONS.md (SO1)
Run:   python3 diagonal_first_matching.py         (numpy only)
Checks: columns moved, and the spread of minimum degree's multiply-adds over ten numberings.
"""
from collections import deque
import numpy as np

def mesh(m, taps):
    """An m by m resistive mesh with one voltage source a tap; returns the pattern, unknowns = nodes then branches."""
    n = m * m; S = np.eye(n + len(taps), dtype=bool)
    for i in range(n):
        for j in ([i + 1] if (i + 1) % m else []) + ([i + m] if i + m < n else []): S[i, j] = S[j, i] = True
    for b, t in enumerate(taps): S[n + b, n + b] = False; S[n + b, t] = S[t, n + b] = True
    return S

def match(S, shortest):
    """row_of[column]: each column's pivot row. Every diagonal the pattern has is taken first."""
    n = len(S); rows_of = [np.flatnonzero(S[:, j]) for j in range(n)]
    row_of = [j if S[j, j] else -1 for j in range(n)]; column_of = {r: j for j, r in enumerate(row_of) if r >= 0}
    for start in (j for j in range(n) if row_of[j] < 0):
        came, line, end = {}, deque([start]), None
        while end is None and shortest:                                  # breadth first: the nearest free row
            j = line.popleft()
            for r in rows_of[j]:
                if r in came: continue
                came[r] = j
                if r not in column_of: end = r; break
                line.append(column_of[r])
        trail = [(start, iter(rows_of[start]))]
        while end is None:                                               # depth first: follow the first row unseen
            j, rows = trail[-1]; r = next((r for r in rows if r not in came), None)
            if r is None: trail.pop(); continue
            came[r] = j
            if r in column_of: trail.append((column_of[r], iter(rows_of[column_of[r]])))
            else: end = r
        r = end
        while True:                                                      # flip the path
            j = came[r]; previous = row_of[j]; row_of[j] = r; column_of[r] = j
            if j == start: break
            r = previous
    return np.array(row_of)

def minimum_degree_pairs(S):
    n = len(S); near = [set(np.flatnonzero(S[i] | S[:, i])) - {i} for i in range(n)]; left, pairs = set(range(n)), 0
    while left:
        i = min(left, key=lambda i: (len(near[i]), i)); left.discard(i); pairs += len(near[i]) ** 2
        for j in near[i]: near[j] |= near[i]; near[j] -= {i, j}
    return pairs

m, taps = 14, (0, 90, 195)
S, rng = mesh(m, taps), np.random.default_rng(0)
counts = {True: [], False: []}; moved = {True: [], False: []}
for trial in range(10):
    p = rng.permutation(len(S)) if trial else np.arange(len(S)); T = S[np.ix_(p, p)]
    for shortest in (True, False):
        row_of = match(T, shortest)
        assert sorted(row_of) == list(range(len(S))) and T[row_of, np.arange(len(S))].all()
        moved[shortest].append(int((row_of != np.arange(len(S))).sum()))
        counts[shortest].append(minimum_degree_pairs(T[row_of]))
for shortest, name in ((True, "shortest path"), (False, "depth first")):
    c, k = counts[shortest], moved[shortest]
    print(f"{name:13s}: columns off the diagonal {min(k)} to {max(k)}, pairs {min(c)} to {max(c)} ({max(c) / min(c):.1f}x)")
assert max(moved[True]) == 2 * len(taps) and max(counts[True]) < 1.6 * min(counts[True])
assert max(counts[False]) > 1.5 * max(counts[True])
