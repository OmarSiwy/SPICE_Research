#!/usr/bin/env python3
"""Wall time and peak memory of the sized `.four` amplifiers, today and with each part of the trial, in turns, the least of each: timed.sh all python3 -I times.py <circuit-spice of trial.patch> <folder of the sized decks> [turns]"""
import os
import resource
import subprocess
import sys
import time

KEPT = {"FOUR_KEPT": "save"}
GROUND = {**KEPT, "FOUR_GROUND": "1", "FOUR_CERTIFY": "1"}
ARMS = {"today": {}, "columns": KEPT, "one evaluation": GROUND, "and the parabola": {**GROUND, "FOUR_CURVE": "1"}}
program, folder, turns = sys.argv[1], sys.argv[2], int(sys.argv[3]) if len(sys.argv) > 3 else 5
CASES = [("four_amplifier_10000", threads, turns) for threads in (1, 2, 4, 8)] + [("four_amplifier_100000", threads, max(2, turns // 2)) for threads in (4, 8)]
for deck, threads, count in CASES:
    least, peak = dict.fromkeys(ARMS, 1e9), dict.fromkeys(ARMS, 0)
    for turn in range(count):
        for arm in list(ARMS)[turn % len(ARMS):] + list(ARMS)[:turn % len(ARMS)]:
            began = time.perf_counter()
            child = subprocess.Popen([program, f"{folder}/{deck}.sp", f"threads={threads}"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env={**os.environ, **ARMS[arm]})
            _, _, used = os.wait4(child.pid, 0)
            least[arm], peak[arm] = min(least[arm], time.perf_counter() - began), max(peak[arm], used.ru_maxrss // 1024)
    print(f"{deck:24} {threads} threads, least of {count}: " + "; ".join(f"{arm} {least[arm]:.3f} s, {peak[arm]} MB" for arm in ARMS), flush=True)
