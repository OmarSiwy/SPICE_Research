#!/usr/bin/env python3
"""Transient noise by one backward sweep over a trapezoid's trajectory with corners and jumps (D-SS11).

    python3 -I adjoint_trapezoid.py

A linear circuit whose conductances and capacitors change along a recorded run (as a transistor's do), 24 nodes, 40 white
noise sources with densities that change too. The run takes trapezoid steps, backward Euler behind a corner, and a jump of
the state at two events (x+ = J x-, as a located reset leaves). Variance of one output at the end:
  forward    the covariance recursion P+ = F P F' + N, 24 by 24 at every step: the known answer
  backward   one vector carried back through the transposed steps, each source's density read once a step
  by lanes   2,000 noisy transients, as a check of the recursion itself
Kill line, set before the first run: dead if backward and forward differ by over 1e-9 of the variance.
Counts: solves of the backward sweep against the forward recursion's and the lanes'.
"""
import numpy as np

rng = np.random.default_rng(3)
N, M, STEPS = 24, 40, 400
G0 = np.diag(rng.uniform(1, 3, N)); C0 = np.diag(rng.uniform(1, 2, N))
for _ in range(60):
    i, j = rng.choice(N, 2, replace=False); g, c = rng.uniform(0, 1), rng.uniform(0, .3)
    G0[[i, j], [i, j]] += g; G0[i, j] -= g; G0[j, i] -= g
    C0[[i, j], [i, j]] += c; C0[i, j] -= c; C0[j, i] -= c
gm = rng.uniform(-1, 1, (N, N)) * (rng.random((N, N)) < .1)
at = rng.integers(0, N, (M, 2))
B = np.zeros((N, M)); B[at[:, 0], range(M)] += 1; B[at[:, 1], range(M)] -= 1
h = rng.uniform(.01, .05, STEPS); t = np.concatenate([[0], np.cumsum(h)])
order = np.where(np.isin(np.arange(STEPS), [0, 90, 91, 200, 310]), 1, 2)
jump = {150: np.eye(N) - .5 * np.outer(np.eye(N)[3], np.eye(N)[3]), 260: np.eye(N) + .3 * np.outer(np.eye(N)[5], np.eye(N)[7])}
G = lambda s: G0 + gm * np.sin(3 * s); C = lambda s: C0 * (1 + .3 * np.sin(2 * s))
density = lambda s: 1 + .8 * np.sin(np.arange(M) + 4 * s)

# (C1 a + G1 theta) x1 = (C0 a - G0 (1 - theta)) x0 + noise: the charge form, so that a moving C conserves charge.
def step(k):
    th = 1.0 if order[k] == 1 else .5
    left = C(t[k + 1]) / h[k] + th * G(t[k + 1])
    right = C(t[k]) / h[k] - (1 - th) * G(t[k])
    return left, right, density(.5 * (t[k] + t[k + 1])) / h[k]          # white noise held over a step: variance S / h

out = np.zeros(N); out[2] = 1
P = np.zeros((N, N)); solves_forward = 0
for k in range(STEPS):
    if k in jump: P = jump[k] @ P @ jump[k].T
    left, right, s = step(k)
    F, L = np.linalg.solve(left, right), np.linalg.solve(left, B)
    P = F @ P @ F.T + (L * s) @ L.T; solves_forward += N + M
forward = out @ P @ out

y, backward, solves_back = out.copy(), 0.0, 0
for k in reversed(range(STEPS)):
    left, right, s = step(k)
    z = np.linalg.solve(left.T, y); solves_back += 1
    backward += ((B.T @ z) ** 2 * s).sum()
    y = right.T @ z
    if k in jump: y = jump[k].T @ y

lanes = 2000
X = np.zeros((N, lanes))
for k in range(STEPS):
    if k in jump: X = jump[k] @ X
    left, right, s = step(k)
    X = np.linalg.solve(left, right @ X + B @ (np.sqrt(s)[:, None] * rng.standard_normal((M, lanes))))
sampled = (out @ X).var()
print(f"forward {forward:.12g}, backward {backward:.12g}: apart {abs(backward / forward - 1):.1e}; {lanes} noisy runs {sampled:.4g} ({abs(sampled / forward - 1) * 100:.1f}% off, {100 * (2 / lanes) ** .5:.1f}% expected)")
print(f"solves: backward {solves_back}, forward {solves_forward} ({solves_forward / solves_back:.0f}x), the noisy runs {lanes * STEPS} ({lanes}x)")
