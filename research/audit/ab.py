#!/usr/bin/env python3
"""Two vs-drivers (or one under two sets of pins) in turns on the same processors: whether B is faster than A, and has its bytes.
Usage: timed.sh spice-env python3 research/audit/ab.py <A>[,pin=value...] <B>[,pin=value...] [workers=1] [runs=9] [repeats=3] [copy=1] <case>...
A run is the least of its process's repeats; the ratio is the median over the pairs, its order reversed each time. Cases: decks.py. The
processors are $CPUS, which timed.sh gives.
Every turn runs fresh copies of the programs: one file keeps its physical pages, and the same bytes ran 1.39 times slower on unlucky ones.
A second copy of A runs in the same turns. B/A is B over the mean of the two, and the copy's own ratio stands beside it: where that is not
within 0.005 of 1.00 the run cannot tell a hundredth and says so (docs/research/lessons-machine.md 38). copy=0 leaves it out, a third faster."""
import hashlib
import math
import os
import re
import shutil
import statistics
import subprocess
import sys
import tempfile

DECKS = "/home/claude/work/decks"


def run(program, case, options, folder):
    out = folder + "/answers"
    subprocess.run(["taskset", "-c", options["cpus"], program[0], f"{DECKS}/{case}.txt", out, f"workers={options['workers']}", f"repeats={options['repeats']}", *program[1:]],
                   check=True, capture_output=True)
    text = open(out).read()
    if "\nstatus complete" not in text:
        sys.exit(f"{program} did not complete {case}")
    answers = "\n".join(line for line in text.split("\n") if line.startswith(("steps", "row")))
    return min(map(int, re.search(r"^run_ns (.*)$", text, re.M)[1].split())) / 1e6, hashlib.sha1(answers.encode()).hexdigest()


def main():
    options, programs, cases = {"cpus": os.environ.get("CPUS", "4-7"), "workers": "1", "runs": "9", "repeats": "3", "copy": "1"}, [], []
    for word in sys.argv[1:]:
        key, equals, value = word.partition("=")
        if equals and key in options:
            options[key] = value
        elif len(programs) < 2:
            programs.append(word.split(","))
        else:
            cases.append(word)
    if len(programs) < 2 or not cases:
        sys.exit(__doc__)
    ratios = []
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        for case in cases:
            trio = [programs[0], programs[1], programs[0]][:2 + (options["copy"] != "0")]
            times, bytes_of = [[] for _ in trio], [set() for _ in trio]
            for turn in range(int(options["runs"])):
                fresh = [[shutil.copy(program[0], f"{folder}/{turn}-{which}"), *program[1:]] for which, program in enumerate(trio)]
                for which in (range(len(trio)) if turn % 2 == 0 else reversed(range(len(trio)))):
                    ms, digest = run(fresh[which], case, options, folder)
                    times[which].append(ms)
                    bytes_of[which].add(digest)
            pairs = [turn[1] / statistics.mean(turn[::2]) for turn in zip(*times)]
            ratios.append(statistics.median(pairs))
            print(f"{case:22} A {statistics.median(times[0]):9.2f} ms  B {statistics.median(times[1]):9.2f} ms  B/A {ratios[-1]:.3f} ({min(pairs):.3f} to {max(pairs):.3f})  "
                  + ("same bytes" if bytes_of[0] == bytes_of[1] and len(bytes_of[0]) == 1 else "BYTES DIFFER"), flush=True)
            if len(trio) == 3:
                own = statistics.median(second / first for first, _, second in zip(*times))
                print(f"{'':22} A's copy over A {own:.3f}" + ("" if abs(own - 1) <= 0.005 else ": NOT WITHIN 0.005 OF ONE, so a line of a hundredth is not decided"), flush=True)
    print(f"{'geometric mean':22} B/A {math.exp(sum(map(math.log, ratios)) / len(ratios)):.3f}, {options['workers']} worker(s) on {options['cpus']}")


main()
