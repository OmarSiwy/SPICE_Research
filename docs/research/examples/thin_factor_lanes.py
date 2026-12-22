#!/usr/bin/env python3
"""The thin factor in lanes: eliminate independent sets instead of a chain, run rows of one shape together,
through a buffer. Shows the level rule that must count L and U both: levels from U alone return wrong voltages.
Topic: ../06-linear-solver.md   Source: ../sources/r5/solver/REPORT.md (S1), ../sources/r5/check/REPORT.md (section 2)
Run:   python3 thin_factor_lanes.py     (numpy only; a vector operation stands for one SIMD lane group)
"""
import numpy as np

def chain(n, rng):
    """An RC chain, n nodes numbered at random. A third of the links are one way, as a gate is (the output's row reads
    it, its own row reads nothing back), so L and U do not mirror each other. An off-diagonal matching does the same."""
    A = np.diag(rng.uniform(3, 4, n)); name = rng.permutation(n)
    for a, b in zip(name[:-1], name[1:]):
        way = rng.random()
        if way > 1 / 6: A[a, b] -= rng.uniform(.5, 1)
        if way < 5 / 6: A[b, a] -= rng.uniform(.5, 1)
    return A

def order(pattern, independent):
    """Minimum degree one node at a time, or a whole independent set of near-least degree a round."""
    n = len(pattern); near = [set(np.flatnonzero(pattern[i] | pattern[:, i])) - {i} for i in range(n)]
    left, out = set(range(n)), []
    while left:
        least = min(len(near[i]) for i in left); round_, blocked = [], set()
        for i in sorted(left, key=lambda i: (len(near[i]), i)):
            if len(near[i]) > least + independent: break
            if i in blocked: continue
            round_.append(i); blocked |= near[i] | {i}
            if not independent: break
        for i in round_:
            for j in near[i]: near[j] |= near[i]; near[j] -= {i, j}
            left.discard(i); out.append(i)
    return np.array(out)

def factor(B, both):
    """Row by row, whole levels at a time. `both`: a row stands above every row its L names and below every row its U
    names; without it, L alone sets the levels. Returns the level count, the share of rows in lanes, and a solve."""
    n = len(B); S = B != 0
    for k in range(n): S[k + 1:, k + 1:] |= np.outer(S[k + 1:, k], S[k, k + 1:])
    level = np.zeros(n, int)
    for i in range(n):
        reads = np.flatnonzero(S[i, :i])
        if both: reads = np.union1d(reads, np.flatnonzero(S[:i, i]))
        level[i] = 1 + max(level[reads], default=-1)
    groups = {}
    for i in range(n):                                                   # same level, same shape: one group
        l, u = np.flatnonzero(S[i, :i]), i + 1 + np.flatnonzero(S[i, i + 1:])
        own = np.r_[l, i, u]                                             # updates: (which l, where it lands, U entry)
        moves = [(a, int(np.searchsorted(own, j)), (k, j)) for a, k in enumerate(l)
                 for j in k + 1 + np.flatnonzero(S[k, k + 1:])]
        shape = (level[i], len(l), len(u), tuple(m[:2] for m in moves))
        groups.setdefault(shape, []).append((i, own, [m[2] for m in moves]))
    F, tape = np.zeros((n, n)), sorted(groups.items(), key=lambda g: g[0])
    for (_, nl, nu, moves), rows in tape:
        r = np.array([m[0] for m in rows]); own = np.array([m[1] for m in rows]).T
        buffer = B[r, own].copy()                                        # the work buffer: never eliminate inside L+U
        for a in range(nl):
            buffer[a] /= F[own[a], own[a]]                               # row k's pivot, one a lane
            for at in (t for t, m in enumerate(moves) if m[0] == a):
                k, j = np.array([m[2][at] for m in rows]).T
                buffer[moves[at][1]] -= buffer[a] * F[k, j]
        F[r, own] = buffer                                               # finished values only
    def solve(b):
        y = b.copy()
        for (_, nl, nu, _), rows in tape:
            r = np.array([m[0] for m in rows]); own = np.array([m[1] for m in rows]).T
            for a in range(nl): y[r] -= F[r, own[a]] * y[own[a]]
        for (_, nl, nu, _), rows in reversed(tape):                      # the same groups, last level first
            r = np.array([m[0] for m in rows]); own = np.array([m[1] for m in rows]).T
            t = y[r].copy()
            for a in range(nu): t -= F[r, own[nl + 1 + a]] * y[own[nl + 1 + a]]
            y[r] = t / F[r, r]
        return y
    return level.max() + 1, sum(len(r) for _, r in tape if len(r) > 1) / n, solve

rng, wrong = np.random.default_rng(3), 0
for trial in range(20):
    A = chain(200, rng); b = rng.normal(size=200); exact = np.linalg.solve(A, b)
    for name, independent in (("minimum degree", 0), ("independent sets", 1)):
        p = order(A != 0, independent); levels, lanes, solve = factor(A[np.ix_(p, p)], both=True)
        x = np.empty(200); x[p] = solve(b[p])
        assert np.abs(x - exact).max() < 1e-12 * np.abs(exact).max() * 1e2
        if trial == 0: print(f"{name:17s} levels {levels:3d}, rows in lanes {lanes:.0%}")
    _, _, solve = factor(A[np.ix_(p, p)], both=False)
    x = np.empty(200); x[p] = solve(b[p]); wrong += np.abs(x - exact).max() > 1e-6
print(f"levels from one triangle only: {wrong} of 20 shuffled numberings give finite, wrong answers")
assert levels < 20 and wrong > 0
