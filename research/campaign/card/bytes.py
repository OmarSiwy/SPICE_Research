#!/usr/bin/env python3
"""The loop of kernel/loop.cu priced from the bytes its kernels move, on the problem itself.

    python3 bytes.py <problem file> <width> <rounds> <evaluations a device> <applications>

Every load and store of every kernel is counted from the source. `in order`: the row of a value holds all steps side by
side and its threads read it together. `scattered`: reached through an index. Three prices of a round and an application:
  as laid out    scattered rows cost the whole pool row (all slots) where they come from a pool, everything from memory
  every sector   the worst: each scattered 8 bytes cost a 32-byte sector, nothing is ever found in a cache
Rates: copy at 1 GiB, measured (r4 gpu T3), H100 2.95 TB/s, A100 1.65. Evaluation: run 1, its own bytes inside. Launches:
run 1. The time chains: 106 and 141 ns a dependent step (r4 gpu T5). NOT measured: scattered reads on a card.
"""
import sys
import numpy as np
path, W, rounds, evals, applied = sys.argv[1], int(sys.argv[2]), int(sys.argv[3]), float(sys.argv[4]), int(sys.argv[5])
f = open(path, "rb"); N, n, D, S, cards, words, breaks, E = map(int, np.fromfile(f, np.int32, 8)); np.fromfile(f, np.float64, 10)
node_of, partner = np.fromfile(f, np.int32, n), np.fromfile(f, np.int32, n); start = np.fromfile(f, np.int32, n + 1); np.fromfile(f, np.int32, E); dev = np.fromfile(f, np.int32, 6 * D).reshape(D, 6)
unknown = np.full(N, False); unknown[node_of] = True; free = unknown[dev[:, 1:5]]
have = {"G": [(0, 0), (0, 1), (0, 3), (3, 0), (3, 3)], "C": [(a, b) for a in (0, 1, 3) for b in (0, 1, 3)]}
items = 0
for M in have.values():
    for r in range(4):
        for k in range(4): items += int((free[:, r] & free[:, k]).sum()) * sum((r == 2 or a == r) and (k == 2 or b == k) for a, b in M)
at = int(free.sum()); on_source = 4 * D - at; blocks = int(((partner < 0) | (np.arange(n) < partner)).sum()); w, P = evals / rounds, W + 16; j = applied / rounds; steps_out = N
#           in order                          scattered from pools   scattered, lanes adjacent   (bytes a step of the window)
round_ = {"take_point": (D * 96, D * 32, 0), "carry": (D * (152 + 32 + 96 + 24), D * 32, 0), "sum_nodes": (n * 24, 0, at * 24), "sum_entries": (E * 16, 0, items * 8), "invert": (blocks * 64, 0, blocks * 64),
          "sites": (3 * D * 56, 0, 0), "right_side": (n * 64, n * 8, n * 16), "solution": (n * (8 * j + 16), n * 8, 0), "after_solve": (D * (32 + 152 + 32 + 64 + 64), D * 32, D * 32), "sources": (0, 0, on_source * 16), "x": (n * 8, n * 16, 0), "publish and move": (D * 90, D * 24, at * 8)}
apply_ = {"precondition": (blocks * 64, 0, n * 24), "product": (E * 16 + n * 16, 0, E * 8), "through_time": (n * 40, 0, 0), "two passes": (n * 2 * ((j + 1) / 2 * 24 + 16), 0, 0)}
total = lambda t: [sum(v[i] for v in t.values()) * w for i in range(3)]
R, A = total(round_), total(apply_)
print(f"{N} nodes, {D} transistors, {E} entries, {items} device values pulled into them; mean window {w:.1f} steps")
print(f"a round moves {sum(R) / 1e6:.0f} MB, {100 * (R[1] + R[2]) / sum(R):.0f}% of it scattered; an application {sum(A) / 1e6:.0f} MB, {100 * (A[1] + A[2]) / sum(A):.0f}%; the whole loop {(rounds * sum(R) + applied * sum(A)) / 1e9:.1f} GB")
evaluation = {"H100": [(1, 24.5), (4096, 26.5), (16384, 26.8), (65536, 45.9), (163840, 91.0), (327680, 163.4), (655360, 309.6)], "A100": [(1, 27.2), (4096, 29.5), (16384, 32.8), (65536, 73.6), (163840, 149.5), (327680, 276.0), (655360, 525.7)]}
for card, copy, launch, wait, chain in (("H100", 2.95e6, 3.33, 6.9, .106), ("A100", 1.65e6, 3.95, 5.9, .141)):
    x, y = zip(*evaluation[card]); ev = rounds * np.interp(D * w, x, y)
    launches = rounds * (27 * launch + 3 * wait) + applied * (7 * launch + wait)        # the program's own: 27 kernels a round, four of them evaluations, and three waits
    chains = rounds * 3 * w * chain * 2 + applied * 2 * w * chain * 2
    laid = [R[0] + R[1] * P / w + R[2], A[0] + A[1] * P / w + A[2]]; worst = [R[0] + 4 * (R[1] + R[2]), A[0] + 4 * (A[1] + A[2])]
    for name, (r, a) in (("as laid out", laid), ("every sector", worst)):
        m = (rounds * r / copy, applied * a / copy); print(f"{card} {name:13}: evaluation {ev / 1e3:4.1f}, launches and waits {launches / 1e3:4.1f}, time chains {chains / 1e3:4.1f}, bytes {m[0] / 1e3:4.1f} in rounds + {m[1] / 1e3:4.1f} in applications; ALL {(ev + launches + chains + sum(m)) / 1e3:5.1f} ms")
