"""Depth of a triangular solve: one launch a row level, or one a supernode with inverted pivot blocks.

Shows   replacing each supernode's pivot block by its inverse turns its rows into one product, so a
        solve needs supernode levels instead of row levels; the answer moves by rounding only.
Topic   ../08-gpu.md, ../verdicts/08b-gpu-factor-and-solve.md (F1, U3)
Source  sources/r4/gpu/REPORT.md section 1 (solves) and T7
Run     python3 -I card_solve_inverted_blocks.py
"""
import numpy as np

rng = np.random.default_rng(1)
width, blocks = 8, 15                                    # a binary tree of 15 supernodes, 8 wide
n = width * blocks
parent = [None if b == blocks - 1 else blocks - 1 - (blocks - 2 - b) // 2 for b in range(blocks)]
L = np.zeros((n, n))
for b in range(blocks):
    s = slice(b * width, (b + 1) * width)
    L[s, s] = np.tril(rng.uniform(-1, 1, (width, width)), -1) + 4 * np.eye(width)
    p = parent[b]
    while p is not None:                                 # rows of every ancestor
        L[p * width:(p + 1) * width, s] = rng.uniform(-1, 1, (width, width))
        p = parent[p]
rhs = rng.uniform(-1, 1, (n, 64))                        # 64 right-hand sides, lanes adjacent

row = np.zeros(n, int)
for i in range(n):
    d = np.nonzero(L[i, :i])[0]
    row[i] = 0 if len(d) == 0 else row[d].max() + 1
x = np.zeros_like(rhs)
for lv in range(row.max() + 1):                          # one launch a level
    i = np.nonzero(row == lv)[0]
    x[i] = (rhs[i] - np.tril(L, -1)[i] @ x) / L[i, i][:, None]

node = np.zeros(blocks, int)
for b in range(blocks):
    d = [c for c in range(b) if L[b * width:(b + 1) * width, c * width:(c + 1) * width].any()]
    node[b] = 0 if not d else max(node[c] for c in d) + 1
inverse = [np.linalg.inv(L[b * width:(b + 1) * width, b * width:(b + 1) * width]) for b in range(blocks)]
y = np.zeros_like(rhs)
for lv in range(node.max() + 1):
    for b in np.nonzero(node == lv)[0]:                  # independent blocks, one launch
        s = slice(b * width, (b + 1) * width)
        y[s] = inverse[b] @ (rhs[s] - L[s, :b * width] @ y[:b * width])

print(f"launches: {row.max() + 1} row levels, {node.max() + 1} supernode levels")
print(f"largest difference {np.abs(x - y).max():.1e}, residual {np.abs(L @ y - rhs).max():.1e}")
assert (node.max() + 1) * width == row.max() + 1
assert np.abs(L @ y - rhs).max() < 1e-13 and np.abs(x - y).max() < 1e-13
print("PASS")
