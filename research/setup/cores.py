#!/usr/bin/env python3
"""A region's wall time on one worker and on more, in turns, for one or two probe drivers.
Usage: timed.sh spice-env python3 research/setup/cores.py <driver>... [workers=1,2,4] [runs=11] [region=symbolic] <case>...
Workers are pinned to as many of the processors that timed.sh gave (`$CPUS`, "a-b"). The ratio is the median over the rounds: one worker over more, and the first driver over the second.
Every run is of a fresh copy of its program, as in ../audit/ab.py."""
import hashlib
import os
import re
import shutil
import statistics
import subprocess
import sys

options = {"workers": "1,2,4", "runs": "11", "region": "symbolic"}
words = []
for word in sys.argv[1:]:
    key, equals, value = word.partition("=")
    if equals and key in options:
        options[key] = value
    else:
        words.append(word)
drivers, cases = [w for w in words if "/" in w], [w for w in words if "/" not in w]
teams = [int(w) for w in options["workers"].split(",")]
first = int(os.environ["CPUS"].split("-")[0])
out, copy = f"/dev/shm/cores-{first}.out", f"/dev/shm/cores-{first}.driver"
ways = [(d, w) for d in drivers for w in teams]
for case in cases:
    took, answers = {way: [] for way in ways}, set()
    for turn in range(int(options["runs"])):
        for driver, workers in ways if turn % 2 == 0 else ways[::-1]:
            shutil.copy(driver, copy)
            subprocess.run(["taskset", "-c", f"{first}-{first + workers - 1}", copy, f"/home/claude/work/decks/{case}.txt", out, f"workers={workers}", "repeats=1"], check=True, capture_output=True)
            text = open(out).read()
            took[driver, workers].append(int(re.search(rf"^region {options['region']} \d+ \d+ (\d+)$", text, re.M)[1]) / 1e6)
            answers.add(hashlib.sha1("\n".join(line for line in text.split("\n") if line.startswith(("steps", "row"))).encode()).hexdigest())
    print(f"{case}: {options['region']}, {'the same bytes' if len(answers) == 1 else 'BYTES DIFFER'}")
    for driver, workers in ways:
        own = took[driver, workers]
        line = f"  {driver.split('/')[-3]:<14} {workers:2} worker(s) {statistics.median(own):7.2f} ms (least {min(own):.2f})"
        if workers != teams[0]:
            line += f"; one over it {statistics.median(a / b for a, b in zip(took[driver, teams[0]], own)):.3f}"
        if driver != drivers[0]:
            line += f"; {drivers[0].split('/')[-3]} over it {statistics.median(a / b for a, b in zip(took[drivers[0], workers], own)):.3f}"
        print(line, flush=True)
os.remove(copy)
