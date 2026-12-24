#!/usr/bin/env python3
"""The drivers of this folder in turns on one core of a quiet group: per file and way, the median over the turns of every number a line names.
Every turn runs a fresh copy of each program: the pages a file happens to get can cost up to 1.39 times (research/audit/ab.py).
Usage: timed.sh python3 research/espice/turns.py [turns=5] [ways=<way>,...] [threads=1] <name>=<driver> ... <file.sys>..."""
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile

options, programs, files = {"turns": "5", "ways": "", "threads": "1"}, {}, []
for word in sys.argv[1:]:
    key, equals, value = word.partition("=")
    if equals and key in options:
        options[key] = value
    elif equals:
        programs[key] = value.split(",")
    else:
        files.append(word)
first, _, last = os.environ.get("CPUS", "0-15").partition("-")
threads = int(options["threads"])
cores = f"{first}-{int(first) + threads - 1}" if threads > 1 else first
seen = {}
for turn in range(int(options["turns"])):
    for file in files:
        for name in list(programs)[:: 1 if turn % 2 == 0 else -1]:
            with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
                copy = shutil.copy(programs[name][0], folder)
                out = subprocess.run(["taskset", "-c", cores, copy, *programs[name][1:], file], capture_output=True, text=True, check=True)
            for line in (out.stdout + out.stderr).splitlines():
                deck, way, *rest = line.split()
                if options["ways"] and way not in options["ways"].split(","):
                    continue
                numbers = {k: v for k, v in re.findall(r"([a-z]+) ([0-9][0-9.e+-]*)", " ".join(rest)) if k != "sum"}
                for key, value in numbers.items():
                    seen.setdefault((deck, f"{name}:{way}"), {}).setdefault(key, []).append(float(value))
                if not numbers:
                    seen.setdefault((deck, f"{name}:{way}"), {})
for file in files:
    for (deck, way), numbers in seen.items():
        if deck == os.path.splitext(os.path.basename(file))[0]:
            times = {k: statistics.median(v) for k, v in numbers.items()}
            print(f"{deck:17} {way:32}", *(f"{k} {times[k] / 1000:.1f}" if k in ("setup", "first", "pivoted", "refactor", "solve") else f"{k} {times[k]:.3g}" for k in times), flush=True)
