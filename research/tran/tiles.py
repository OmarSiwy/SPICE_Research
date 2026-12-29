#!/usr/bin/env python3
"""Cycles and instructions of whole runs by the length of a tile (TILE, blocks of 256), in turns, over today's of the same turn: the median, and the least over the least.
    timed.sh python3 tiles.py <driver with tiles> <rounds> <workers> <tile>,... <deck.txt>..."""
import collections
import os
import re
import statistics
import subprocess
import sys

PERF = os.environ.get("PERF", "/nix/store/nm6p6j6ic4b8nh1d1wnq4cfy8d56z9r0-perf-linux-7.3.6/bin/perf")
driver, rounds, workers, tiles, decks = sys.argv[1], int(sys.argv[2]), sys.argv[3], ["", *sys.argv[4].split(",")], sys.argv[5:]
got = collections.defaultdict(list)
for turn in range(rounds):
    for deck in decks:
        for tile in tiles if turn % 2 == 0 else tiles[::-1]:
            env = {k: v for k, v in os.environ.items() if k != "TILE"} | ({"TILE": tile} if tile else {})
            out = f"/dev/shm/tiles.{os.getpid()}"
            text = subprocess.run([PERF, "stat", "-x", ",", "-e", "cycles:u,instructions:u", "taskset", "-c", os.environ.get("CPUS", "4-7") if workers != "1" else os.environ.get("CPUS", "4").split("-")[0],
                                   driver, deck, out, f"workers={workers}", "repeats=1"], env=env, capture_output=True, text=True, check=True).stderr
            told = open(out).read()
            assert "\nstatus complete" in told, (deck, tile)
            os.remove(out)
            got[deck, tile].append((*(float(line.split(",")[0]) / 1e9 for line in text.split("\n") if line and line[0].isdigit()), int(re.search(r"^run_ns (\d+)", told, re.M)[1]) / 1e6))
for deck in decks:
    base = got[deck, ""]
    print(f"{os.path.basename(deck)[:-4]:14} today {min(b[0] for b in base):7.2f} G cycles {base[0][1]:7.2f} G instructions {min(b[2] for b in base):8.0f} ms;", end="")
    for tile in tiles[1:]:
        rows = got[deck, tile]
        print(f"  {tile}: {statistics.median(r[0] / b[0] for r, b in zip(rows, base)):.3f} {min(r[0] for r in rows) / min(b[0] for b in base):.3f} ({rows[0][1] / base[0][1]:.3f}; ms {min(r[2] for r in rows) / min(b[2] for b in base):.3f})", end="")
    print()
