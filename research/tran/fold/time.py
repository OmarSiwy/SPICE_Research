#!/usr/bin/env python3
"""Cycles and instructions a transistor of kernels run alone, in turns, the least of each: timed.sh python3 time.py <rounds> <program>:<kernel>..."""
import collections
import os
import subprocess
import sys

PERF = os.environ.get("PERF", "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf")
TURNS, core = 4000, os.environ.get("CPUS", "4").split("-")[0]
got = collections.defaultdict(list)
for _ in range(int(sys.argv[1])):
    for what in sys.argv[2:]:
        program, kernel = what.split(":")
        text = subprocess.run([PERF, "stat", "-x", ",", "-e", "cycles:u,instructions:u", "taskset", "-c", core, program, kernel, str(TURNS)], capture_output=True, text=True, check=True).stderr
        got[what].append([float(line.split(",")[0]) / (64 * TURNS) for line in text.split("\n") if line and line[0].isdigit()])
print(f"{'kernel':>14} {'cycles':>7} {'median':>7} {'instr':>7} {'IPC':>5}")
for what in sys.argv[2:]:
    rows = sorted(got[what])
    print(f"{what.split(':')[1]:>14} {rows[0][0]:7.0f} {rows[len(rows) // 2][0]:7.0f} {rows[0][1]:7.0f} {rows[0][1] / rows[0][0]:5.2f}")
