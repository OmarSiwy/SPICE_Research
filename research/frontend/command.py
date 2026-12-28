#!/usr/bin/env python3
"""What the command itself does with the runs of a deck, for the suites ask the library and name the workers: that a Monte
Carlo started as a user types it goes on several threads, and that its table is the same at every number of them, and whether one worker or four have read the deck.

Usage: python3 -I command.py <circuit-spice>
Ends with 1 and a line for each fault. On a machine that gives it one core it holds the bytes alone.
"""
import os
import re
import subprocess
import sys
import tempfile

RUNS = 32
# `large_deck` of tools/spice.zig.
LARGE = 2 << 20
DECK = f"""runs as they are typed
.subckt cell a
r1 a b {{agauss(1k,50,1)}}
c1 b 0 {{agauss(1n,30p,1)}}
.ends
v1 a 0 pulse(0 1 0 1p 1p 1 2)
x1 a cell
.op
.tran 20n 2u
.meas tran half when v(x1.b)=0.5 rise=1
"""

# 300 kilohm in 300 pieces and as much behind them, swept twice. The runs of a deck stand on the first, whose circuit the command has built before any of
# them: on 28 December it lay in memory that the second run took again, and the command ended by a signal. No test of the library builds one ahead.
SWEPT = "two sweeps\n.param x=1\nv1 a0 0 1\n" + "".join(f"r{i} a{i} a{i + 1} {{1k*x}}\nc{i} a{i + 1} 0 1p\n" for i in range(300)) + "rl a300 0 300k\n.dc r1 1 1k 100\n.dc v1 0 1 0.01\n.meas dc half find v(a300) at=1\n"


def run(spice, folder, deck, *words):
    """What the command prints on `deck`, and the bytes of its table."""
    (path, table) = (os.path.join(folder, name) for name in ("deck.sp", "table.csv"))
    open(path, "w").write(deck)
    done = subprocess.run([spice, path, f"out={table}", *words], capture_output=True, text=True)
    if done.returncode:
        raise SystemExit(f"it ended with {done.returncode}: {done.stderr}")
    return done.stdout, open(table, "rb").read()


def main():
    spice = os.path.abspath(sys.argv[1])
    cores = len(os.sched_getaffinity(0))
    faults = []
    with tempfile.TemporaryDirectory() as folder:
        told, table = run(spice, folder, DECK + f".mc {RUNS}\n")
        found = re.search(r"^up to (\d+) runs at a time$", told, re.M)
        due = min(cores, RUNS)
        if due > 1 and (found is None or int(found[1]) != due):
            faults.append(f"{RUNS} runs on {cores} cores without 'threads=': {found[0] if found else 'one after another'}, not {due} at a time")
        for threads in (1, 4, 16):
            if run(spice, folder, DECK + f".mc {RUNS}\n", f"threads={threads}")[1] != table:
                faults.append(f"threads={threads} has another table than none")
        # Four workers read a deck from 2 MB on, one below it.
        for pad, side in ((LARGE - 4096, "under"), (LARGE + 4096, "over")):
            lines = "* a comment as long as many a card of a layout is\n" * (pad // 50)
            if run(spice, folder, DECK + lines + f".mc {RUNS}\n")[1] != table:
                faults.append(f"a deck just {side} the size that several workers read has another table")
        if "at a time" in run(spice, folder, DECK)[0]:
            faults.append("a deck of one run speaks of several")
        for threads in (1, 4):
            told = run(spice, folder, SWEPT, f"threads={threads}")[0]
            # A divider of two equal halves at 1 V.
            half = re.findall(r"^\s*half\s*=?\s*(\S+)", told, re.M)
            if not half or abs(float(half[-1]) - 0.5) > 1e-9:
                faults.append(f"the second of two sweeps finds {half}, not 0.5, threads={threads}")
    print("\n".join(faults) or f"{due} runs at a time without 'threads=', one table at 1, 4 and 16")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
