#!/usr/bin/env python3
"""The run of a large balance with and without the check of P25: timed.sh python3 clock.py <the program before> <the program now>
Amplifiers of 10,000 and 100,000 devices, unfolded, one thread and four, in turns beside a second copy of the program before; the least of each and the memory at the peak."""
import os
import subprocess
import sys
import tempfile
import time

BEFORE, NOW = sys.argv[1:3]
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "balance"))
sys.argv[1:] = ["-", "-"]
import decks  # noqa: E402

PROGRAMS = {"before": BEFORE, "now": NOW, "copy": BEFORE}
with tempfile.TemporaryDirectory() as folder:
    for devices, turns in ((10000, 7), (100000, 4)):
        with open(f"{folder}/d.cir", "w") as file:
            file.write(f"t\n{decks.sized(devices)}.options fold=0\n.hb 100meg 7\n.end\n")
        for threads in (1, 4):
            least, peak = dict.fromkeys(PROGRAMS, 1e9), {}
            for turn in range(turns):
                for name in list(PROGRAMS)[:: 1 if turn % 2 else -1]:
                    began = time.perf_counter()
                    run = subprocess.Popen([PROGRAMS[name], f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", f"threads={threads}"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                    used = os.wait4(run.pid, 0)[2]
                    least[name], peak[name] = min(least[name], time.perf_counter() - began), used.ru_maxrss / 1024
            print(f"{devices} devices, {threads} threads: before {least['before']:.3f} s, now {least['now']:.3f}, {least['now'] / least['before']:.3f} of it, the copy {least['copy'] / least['before']:.3f}; {peak['before']:.0f} and {peak['now']:.0f} MB", flush=True)
