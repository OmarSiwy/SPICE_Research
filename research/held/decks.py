#!/usr/bin/env python3
"""A layout as a description for the driver: decks.py <folder> <case>... (digital_pll, caravel_clocking).

The case is the campaign's ($TESTBED_DATA/cases/<case>.txt); a layout has no operating point from a cold start, so the transient starts
at the voltages the campaign settled it to, the first row of ngspice's own run. 64 nodes are watched."""
import os
import struct
import sys

DATA = os.path.join(os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data"), "cases")
for case in sys.argv[2:]:
    text = open(os.path.join(DATA, case + ".txt")).read().rstrip("\n").split("\n")
    nodes = [line.split()[1] for line in text if line.startswith("node ")]
    with open(os.path.join(DATA, case + ".ngspice"), "rb") as answers:
        _, columns = struct.unpack("<2q", answers.read(16))
        first = struct.unpack(f"<{columns + 1}d", answers.read(8 * (columns + 1)))
    cut = next(i for i, line in enumerate(text) if line.startswith("tran"))
    starts = [f"start {node} {volts!r}" for node, volts in zip(nodes, first[1:])]
    watch = "watch " + " ".join(nodes[i * len(nodes) // 64] for i in range(64))
    with open(os.path.join(sys.argv[1], case + ".txt"), "w") as out:
        out.write("\n".join(text[:cut] + starts + text[cut:] + [watch]) + "\n")
