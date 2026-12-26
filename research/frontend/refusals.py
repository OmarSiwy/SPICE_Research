#!/usr/bin/env python3
"""What keeps other people's netlists from being read: `circuit-spice check` over every netlist under some folders, the reasons grouped and counted.

    python3 -I refusals.py <circuit-spice> <folder>...

A netlist that includes another stands for itself; the count is of netlists a reason stands in, not of places. Runs no analysis.
"""
import collections
import concurrent.futures
import os
import re
import subprocess
import sys

ENDS = (".cir", ".sp", ".net", ".spice", ".ckt", ".spi")


def check(spice, path):
    try:
        run = subprocess.run([spice, "check", path], capture_output=True, text=True, timeout=60, errors="replace")
    except subprocess.TimeoutExpired:
        return path, -1, {"over 60 s": ("", "")}
    found = {}
    for place, line, why in re.findall(r"^(.*?):(\d+): refused: (.*)$", run.stdout + run.stderr, re.M):
        found.setdefault(re.sub(r"'[^']*'", "'..'", re.sub(r"[-+]?\d[\d.e+-]*", "N", why)), (f"{os.path.basename(place)}:{line}", why))
    return path, run.returncode, found


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    decks = sorted(os.path.join(folder, name) for root in sys.argv[2:] for folder, _, names in os.walk(root) for name in names if name.lower().endswith(ENDS))
    count, first, read, alone = collections.Counter(), {}, 0, collections.Counter()
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        for _, code, found in pool.map(lambda path: check(sys.argv[1], path), decks):
            read += code == 0
            for reason, where in found.items():
                count[reason] += 1
                first.setdefault(reason, where)
            if len(found) == 1:
                alone[next(iter(found))] += 1
    print(f"{len(decks)} netlists, {read} read")
    for reason, number in count.most_common():
        print(f"{number:5} {alone[reason]:5} alone  {first[reason][1][:110]}  ({first[reason][0]})")


if __name__ == "__main__":
    main()
