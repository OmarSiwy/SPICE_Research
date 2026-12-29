#!/usr/bin/env python3
"""What each region of a run gains from more workers, by a driver built with -Dprobe, in turns, the least run of each kind.
    timed.sh all python3 threads.py <driver> <rounds> <deck.txt>...
Workers sit on whole groups of four cores that share a third cache: 1 on core 4, 2 on 4-5, 4 on 4-7, 8 on 0-7; 8x two on each of four groups."""
import collections
import os
import subprocess
import sys

KINDS = (("1", 1, "4"), ("2", 2, "4-5"), ("4", 4, "4-7"), ("8", 8, "0-7"), ("8x", 8, "0,1,4,5,8,9,12,13"))
GROUPS = {"evaluate": ("evaluate",), "assemble": ("assemble",), "linear": ("factor", "solve"), "step": ("step_control", "stamp_linear"), "rest": ("converge", "events", "commit_snapshot", "output")}
driver, rounds, decks = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
best = {}
for _ in range(rounds):
    for deck in decks:
        for kind, workers, cores in KINDS:
            out = f"/dev/shm/tran-threads.{os.getpid()}"
            subprocess.run(["taskset", "-c", cores, driver, deck, out, f"workers={workers}", "repeats=1"], check=True, capture_output=True)
            at = collections.Counter()
            whole = False
            for line in open(out, errors="replace"):
                w = line.split()
                if w and w[0] == "row":
                    break
                whole = whole or w == ["status", "complete"]
                if w and w[0] == "region":
                    at[w[1]] = int(w[4]) / 1e6
            os.remove(out)
            if not whole:  # a refused pin ends as `cancelled`, with exit code 0
                sys.exit(f"{deck} with {workers} workers: not complete")
            row = [sum(at[r] for r in regions) for regions in GROUPS.values()]
            if (deck, kind) not in best or sum(row) < sum(best[deck, kind]):
                best[deck, kind] = row
print(f"{'circuit':20}{'workers':>8}{'loop, ms':>10}" + "".join(f"{g:>10}" for g in GROUPS) + "   over one worker: loop, then each")
for deck in decks:
    one = best[deck, "1"]
    for kind, _, _ in KINDS:
        row = best[deck, kind]
        print(f"{os.path.basename(deck)[:-4].removesuffix('.tran')[:19]:20}{kind:>8}{sum(row):10.1f}" + "".join(f"{x:10.1f}" for x in row) + f"   {sum(one) / sum(row):5.2f}" + "".join(f"{a / b if b > 0.05 else 0:6.2f}" for a, b in zip(one, row)))
