#!/usr/bin/env python3
"""The fresh pivoted factor: Gilbert-Peierls with threshold pivoting, symmetric pruning of the search, and a resume at
the step where a frozen-pattern replay fails. Pruning drops edges of the search graph, never a row of the answer.
Topic: ../06-linear-solver.md   Source: ../sources/r5/audit-linear/REPORT.md (section 3, item 1); Eisenstat and Liu
Run:   python3 pivoted_factor_pruning.py          (numpy only)
Checks: L, U and the pivots bit for bit with and without pruning; the resumed factor bit for bit the full one.
"""
import numpy as np

class Factor:
    def __init__(self): self.L, self.U, self.rows, self.edges = [], [], [], 0

def factor(A, prune, kept=None, tau=1e-3):
    """Left-looking, by columns. L[k] and U[k]: {row: value}. `kept`: a factor whose steps still hold, to resume from."""
    n, f = len(A), Factor()
    if kept: f.L, f.U, f.rows = list(kept.L), list(kept.U), list(kept.rows)
    step = {r: k for k, r in enumerate(f.rows)}
    leaves = [list(c) for c in f.L]                                      # the rows a search may leave step k by
    pruned = [False] * len(f.L)
    for j in range(len(f.L), n):
        column = {r: A[r, j] for r in np.flatnonzero(A[:, j])}
        seen, out = set(), []
        def search(r):                                                   # rows reached through finished steps
            seen.add(r)
            if r in step:
                for child in leaves[step[r]]:
                    f.edges += 1
                    if child not in seen: search(child)
                out.append(step[r])
        for r in sorted(column): r in seen or search(r)
        x = {r: column.get(r, 0.0) for r in seen}
        for k in sorted(out):                                            # ascending steps: one order of subtraction
            value = x[f.rows[k]]
            for r, l in f.L[k].items(): x[r] -= l * value
        U = {k: x[f.rows[k]] for k in sorted(out)}
        free = {r: v for r, v in x.items() if r not in step}
        largest = max(abs(v) for v in free.values())
        keep = j in free and abs(free[j]) >= tau * largest               # the diagonal, if it passes pivrel
        row = j if keep else min(r for r, v in free.items() if abs(v) == largest)   # ties: the lowest row
        U[j] = free[row]
        f.L.append({r: v / free[row] for r, v in sorted(free.items()) if r != row}); f.U.append(U); f.rows.append(row)
        step[row] = j; leaves.append(list(f.L[j])); pruned.append(False)
        if prune:                                                        # U holds step k and L[k] holds this pivot row:
            for k in U:                                                  # later rows of L[k] are reached through step j
                if k < j and not pruned[k] and row in f.L[k]:
                    pruned[k] = True; leaves[k] = [r for r in f.L[k] if r in step]
    return f

def same(a, b): return a.rows == b.rows and a.L == b.L and a.U == b.U    # dict equality compares every bit but -0

def grid(m, rng):
    n = m * m; A = np.zeros((n, n))
    for i in range(n):
        for j in ([i + 1] if (i + 1) % m else []) + ([i + m] if i + m < n else []):
            g, gm = rng.uniform(.5, 1, 2); A[i, i] += g; A[j, j] += g + gm; A[i, j] -= g; A[j, i] -= g + gm
    return A + np.eye(n) * .1

rng = np.random.default_rng(2)
A = grid(14, rng); n = len(A)
full, pruned = factor(A, False), factor(A, True)
assert same(full, pruned)
print(f"grid of {n}: the search visits {full.edges} edges, {pruned.edges} pruned ({full.edges / pruned.edges:.1f}x fewer), same bits")

# A replay on the frozen pivots fails where a value collapsed. The steps before it are what a fresh factor would repeat.
B = A.copy(); bad = 150; B[bad, bad] -= pruned.U[bad][bad] * (1 - 1e-9)
fresh = factor(B, True)
failed = next(k for k in range(n) if fresh.rows[k] != pruned.rows[k])
kept = Factor(); kept.L, kept.U, kept.rows = fresh.L[:failed], fresh.U[:failed], fresh.rows[:failed]  # the replay's planes
resumed = factor(B, True, kept)
assert same(fresh, resumed)
print(f"the replay fails at step {failed} of {n}: resuming there visits {resumed.edges} edges against {fresh.edges}")
P = np.array(fresh.rows); Lf, Uf = np.eye(n), np.zeros((n, n)); at = {r: k for k, r in enumerate(P)}
for k in range(n):
    for r, v in fresh.L[k].items(): Lf[at[r], k] = v
    for i, v in fresh.U[k].items(): Uf[i, k] = v
assert np.abs(Lf @ Uf - B[P]).max() < 1e-12 * np.abs(B).max() * n
