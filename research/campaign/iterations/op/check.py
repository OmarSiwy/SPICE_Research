#!/usr/bin/env python3
"""The harness against ngspice 45.2 with the same compiled models: voltages and iterations. `check.py <circuit> ...`"""
import json
import os
import re
import subprocess
import sys
import tempfile

NGSPICE = "/home/claude/work/ngosdi/ng/bin/ngspice"
OP = os.path.join(os.environ["TESTBED_DATA"], "build", "op")
for circuit in sys.argv[1:]:
    with tempfile.TemporaryDirectory() as work:
        deck = os.path.join(work, "x.cir")
        subprocess.run([OP, circuit, "deck=" + deck], check=True)
        try:
            log = subprocess.run([NGSPICE, "-b", deck], capture_output=True, text=True, cwd=work, timeout=60)
        except subprocess.TimeoutExpired:
            print(f"{circuit:14s} ngspice takes over a minute")
            continue
        text = log.stdout + log.stderr
        theirs = {n: float(v) for n, v in re.findall(r"^([a-z0-9]+) = ([-+0-9.e]+)\s*$", text, re.M)}
        count = re.search(r"Total iterations = (\d+)", text)
        ladder = "source" if "ource stepping" in text else "gmin" if "gmin stepping" in text else "plain"
        mine = json.loads(subprocess.run([OP, circuit, "print=1"], capture_output=True, text=True).stdout)
        apart = max((abs(theirs[n] - v) / (1e-3 * max(abs(v), abs(theirs[n])) + 1e-6) for n, v in mine["volts"].items() if n in theirs), default=float("nan"))
        print(f"{circuit:14s} ngspice {ladder:6s} {count.group(1) if count else '?':>6s} | harness {mine['how']:6s} {mine['iterations']:6d} | apart {apart:.2g} tolerances | over 1 kV {mine['over_1kV']}")
        if not theirs:
            print(text[-600:])
