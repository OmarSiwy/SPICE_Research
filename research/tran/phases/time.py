#!/usr/bin/env python3
"""Cycles, instructions and decoder's share a transistor of every variant of `phases`, in turns, the least of each.
    timed.sh python3 time.py <phases> <turns of the pack> <rounds> [variant]..."""
import collections
import os
import subprocess
import sys

PERF = os.environ.get("PERF", "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf")
EVENTS = ("cycles:u", "instructions:u", "de_dis_uops_from_decoder.decoder_dispatched:u", "de_dis_uops_from_decoder.opcache_dispatched:u", "ic_cache_fill_l2:u")
program, turns, rounds = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
variants = sys.argv[4:] or ["today4", "today8"] + [f"p{p}w{w}{c}b{b}" for p in (1, 2, 3, 4, 6, 8) for w in (4, 8) for c in "sv" for b in (16, 32, 64)]
core = os.environ.get("CPUS", "4").split("-")[0]
got = collections.defaultdict(list)
for _ in range(rounds):
    for v in variants:
        text = subprocess.run([PERF, "stat", "-x", ",", "-e", ",".join(EVENTS), "taskset", "-c", core, program, v, str(turns)], capture_output=True, text=True, check=True).stderr
        got[v].append([float(line.split(",")[0]) / (64 * turns) for line in text.split("\n") if line and line[0].isdigit()])
base = min(min(got[v])[0] for v in variants if v.startswith("today"))
print(f"{'variant':>10} {'cycles':>7} {'spread':>7} {'over best':>9} {'instr':>7} {'IPC':>5} {'decoder':>8} {'fills L2':>8}")
for v in sorted(variants, key=lambda v: min(got[v])[0]):
    b = min(got[v])
    print(f"{v:>10} {b[0]:7.1f} {max(got[v])[0] / b[0]:7.3f} {b[0] / base:9.3f} {b[1]:7.1f} {b[1] / b[0]:5.2f} {b[2] / (b[2] + b[3]):8.2f} {b[4]:8.2f}")
