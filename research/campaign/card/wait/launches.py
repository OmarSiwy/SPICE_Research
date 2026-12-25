#!/usr/bin/env python3
"""A run's launches, each waited for (`trial=launches`, trial.diff): launches.py <log>. Milliseconds by kernel, the held products by way, dots and updates by their vectors."""
import collections
import re
import sys

total, seen = collections.defaultdict(float), collections.Counter()
by = collections.defaultdict(list)
applications = rounds = 0
for line in open(sys.argv[1], errors="replace"):
    w = line.split()
    if len(w) == 8 and w[0] == "L":
        name, index, stage, held, ns = w[1].removeprefix("window_"), int(w[2]), int(w[3]), int(w[4]), int(w[7])
        if name == "held": name = "held up" if index else "held down"
        if name in ("dots", "update"): by[name, index].append(ns)
        total[name] += ns * 1e-6; seen[name] += 1
        applications += name == "apply"; rounds += name == "solution"
whole = sum(total.values())
print(f"{rounds} rounds, {applications} applications, {sum(seen.values())} launches, {whole / 1e3:.2f} s with each launch's own wait")
for name, ms in sorted(total.items(), key=lambda x: -x[1]):
    print(f"{name:>24} {ms:9.0f} ms {100 * ms / whole:5.1f}% {seen[name]:6} launches {1e3 * ms / seen[name]:7.0f} us each {1e3 * ms / applications:7.0f} us an application")
inside = sum(total[k] for k in ("held down", "held up", "right", "correct", "apply")) + sum(sum(v) for (name, j), v in by.items() if j > 0) * 1e-6
print(f"inside applications: {inside / 1e3:.2f} s, {1e3 * inside / applications:.0f} us each")
for name in ("dots", "update"):
    print(name, "by the vectors before, us:", " ".join(f"{j}:{sum(v) / len(v) * 1e-3:.0f}" for (k, j), v in sorted(by.items()) if k == name and j in (0, 1, 2, 4, 8, 12, 16, 24, 32, 40)))
