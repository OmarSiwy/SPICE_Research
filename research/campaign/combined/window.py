#!/usr/bin/env python3
"""The window solved all at once, with a replay, against the plain loop, on 16 cores: a price from counts (combined.py --save).

    python3 window.py <counts.json> [--linear logic_10k=45,digital_pll=...] [--cores 16]

Written before the first count (22 Dec); the line it serves stands in ideas/ce-lanes.cpp.
Transistors, us, one thread of an EPYC 9V74 (logs/final_88cbf55.txt, logic_10k): an evaluation 0.238; a test 0.0099 (one more
for each lane asked); summing a device into its lane's matrix 0.0244; its charges and the step's bound 0.0412. The window makes
the last three for every lane of every round. All of it is divided by the cores: the best that can be, on both sides alike.
Linear, us an application (matrix batch, one EPYC core and its Intel at home):
  blocks of at most two unknowns (logic_10k, 5,222 unknowns; others by unknowns): 34, 55, 97 at widths 8, 16, 32 for the slowest
  of 16 shares, and 20 for barriers and lines
  the held matrix in stretches of two steps, a stretch to a core, and layouts in blocks (their chain through time as short):
  for each step of a core's share, at least two: a sweep 32, a product 16.4, and 1.4 for each earlier direction there
  (digital_pll's; others by unknowns), and 20
Plain: sweeps, products and factors of the loop on 16 cores, in ms, given by --linear.
"""
import argparse
import json

parser = argparse.ArgumentParser(usage=__doc__)
parser.add_argument("counts")
parser.add_argument("--linear", default="logic_10k=45")
parser.add_argument("--cores", type=int, default=16)
parser.add_argument("--units", help="evaluation,test,sum,step in us in place of the four above: the program since was made faster")
a = parser.parse_args()
linear = {k: float(v) for k, v in (p.split("=") for p in a.linear.split(","))}
EVALUATION, TEST, SUM, STEP = 0.238, 0.0099, 0.0244, 0.0412
if a.units:
    EVALUATION, TEST, SUM, STEP = map(float, a.units.split(","))
SHARE = {8: 34, 16: 55, 32: 97}
SMALL = ("logic_10k", "sram_10k", "ring_10k", "tran_chain_10k", "logic_1k")

for case, rows in json.load(open(a.counts)).items():
    size = rows["ngspice"]["size"]
    devices, unknowns = size["devices"], size["unknowns"]
    print(f"{case}: {devices} transistors, {unknowns} unknowns; ms on {a.cores} cores")
    print(f"  {'':22s} rounds  applied   lanes  evaluations | evaluate   test    sum   step  linear    all | of limit")
    for row, r in rows.items():
        if "refused" in r or row == "ngspice":
            continue
        c, notes = r["counts"], r["notes"]
        width = int(row.split("-W")[1].split("-")[0]) if row.startswith("at-once") else 1
        lanes = c["iterations"]
        steps = lanes if width > 1 else c["steps"] + c["rejected"]
        parts = [c["evaluations"] * EVALUATION, max(c["tests"], lanes * devices) * TEST, lanes * devices * SUM, steps * devices * STEP]
        parts = [p / a.cores / 1e3 for p in parts]
        applied = notes.get("applications", 0)
        if width == 1:
            wait = linear.get(case, float("nan"))
        elif case in SMALL and not row.endswith("held"):
            wait = applied * (SHARE[width] * unknowns / 5222 + 20) / 1e3
        else:
            each = max(2, width / a.cores)
            wait = applied * (each * (32 + 16.4 + 1.4 * applied / max(1, c["rounds"]) / 2) * unknowns / 4091 + 20) / 1e3
        print(f"  {row:22s} {c['rounds']:6d} {applied:8.0f} {lanes:7d} {c['evaluations']:12d} | " + " ".join(f"{p:7.1f}" for p in (*parts[:1], *parts[1:], wait, sum(parts) + wait)) + f" | {r['accuracy']['share']:.3f}{' OVER' if r['accuracy']['share'] > 1 else ''}")
