#!/usr/bin/env python3
"""What the command itself does with the runs of a deck, for the suites ask the library and name the workers: that a Monte
Carlo started as a user types it goes on several threads, and that its table is the same at every number of them, and whether one worker or four have read the deck;
and what it says of a `.pz` with more poles than it prints.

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


def cells(count, card):
    """A node with `count` equal cells of two poles on it: `2 count + 1` poles, two of them the cells' own, `count - 1` times each."""
    return "cells\nv1 in 0 1\nrs in bus 10\ncb bus 0 10f\n" + "".join(f"ra{k} bus a{k} 1k\nca{k} a{k} 0 1f\nrb{k} a{k} b{k} 2k\ncc{k} b{k} 0 2f\n" for k in range(count)) + card + "\n"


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
        # Over 400 values none was printed, nor a word that there are any. The slowest is printed first, a cell's own a rad/s apart are one.
        told = run(spice, folder, cells(250, ".pz"))[0]
        shown = [abs(float(word)) for word in re.findall(r"^  pole\(\d+\) +(\S+)", told, re.M)]
        if "  501 values, which out=<file> writes; the 40 nearest to zero:" not in told or len(shown) != 40 or shown != sorted(shown):
            faults.append(f"of 501 poles it prints {len(shown)}: {told[-200:]}")
        told = run(spice, folder, "divider\nv1 a0 0 1\n" + "".join(f"r{k} a{k} a{k + 1} 1k\n" for k in range(500)) + "rl a500 0 1k\n.op\n")[0]
        if not re.search(r"^  50\d values, which out=<file> writes$", told, re.M):
            faults.append(f"of an operating point of 500 nodes it says {told[-200:]}")
        # Its bound is told from ten seconds on, and that it wakes the threads a large transient does; not where a few are asked for, nor for a small circuit.
        waits = r"^every pole and zero of 10003 unknowns may take up to \S+ min on (\d+) threads?; 'nearest=40'"
        found = re.search(waits, run(spice, folder, cells(5000, ".pz"))[0], re.M)
        if found is None or not min(2, cores) <= int(found[1]) <= 8:
            faults.append(f"10,003 unknowns on {cores} cores: {found and found[0]}")
        for deck in (cells(5000, ".pz nearest=4"), cells(250, ".pz")):
            if "every pole" in run(spice, folder, deck)[0]:
                faults.append("a bound is told where there is nothing to wait for")
    print("\n".join(faults) or f"{due} runs at a time without 'threads=', one table at 1, 4 and 16")
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
