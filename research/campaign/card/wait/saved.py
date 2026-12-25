#!/usr/bin/env python3
"""What a change of kernels saves, whatever its own count did: saved.py <applications> <before's launches log> <after's> [another turn's two logs ...].
Dots and Update by the vectors before them, Right by its stage: the after's mean time less the before's, over the launches of the
first before, scaled to <applications>. Then the kernels the change does not touch, which say how far the two runs' clocks lie apart."""
import collections
import sys


def read(path):
    seen = collections.defaultdict(lambda: [0, 0])
    for line in open(path, errors="replace"):
        w = line.split()
        if len(w) == 8 and w[0] == "L":
            name = w[1].removeprefix("window_")
            key = (name, int(w[2])) if name in ("dots", "update") else (name, int(w[3])) if name == "right" else (name, int(w[2])) if name == "held" else (name, 0)
            seen[key][0] += 1; seen[key][1] += int(w[7]) * 1e-9
    return seen


wanted, logs = int(sys.argv[1]), [read(p) for p in sys.argv[2:]]
first = logs[0]
scale = wanted / first["apply", 0][0]
for before, after in zip(logs[::2], logs[1::2]):
    sums = collections.defaultdict(lambda: [0.0, 0.0])
    for key, (count, _) in first.items():
        if key in before and key in after and before[key][0] and after[key][0]:
            sums[key[0]][0] += count * scale * before[key][1] / before[key][0]
            sums[key[0]][1] += count * scale * after[key][1] / after[key][0]
    changed = {k: sums[k] for k in ("dots", "update", "right")}
    print("a turn:", ", ".join(f"{k} {b:.2f} to {a:.2f} s" for k, (b, a) in changed.items()), f"; saved {sum(b - a for b, a in changed.values()):.2f} s at {wanted} applications")
    print("  untouched, after over before:", ", ".join(f"{k} {a / b:.3f}" for k, (b, a) in sums.items() if k not in changed and b > 0.1))
