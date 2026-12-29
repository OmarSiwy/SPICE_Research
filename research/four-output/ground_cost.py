#!/usr/bin/env python3
"""Instructions of the trial's arms on the circuits of research/kinds as a user runs them, no pin: ground_cost.py <out.tsv> [name ...]    (environment as kinds/arms.py's, $PERF, $DRIVER the plain trial driver; EARLY=0 leaves the early end out)
A line a circuit: its kind, today's instructions, and over them those with the ground row and the early end, and with the parabola as well; the same without the circuit's set-up is not taken off."""
import concurrent.futures
import math
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "kinds"))
import arms  # noqa: E402

GROUND = {"FOUR_GROUND": "1", "FOUR_CERTIFY": "1"}
ARMS = [{}, GROUND, {**GROUND, "FOUR_CURVE": "1"}, {"FOUR_CURVE": "1"}] if os.environ.get("EARLY", "1") == "1" else [{}, {"FOUR_GROUND": "1"}, {"FOUR_GROUND": "1", "FOUR_CURVE": "1"}]


def count(core, knobs):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
        open(f"{work}/deck", "w").write(core)
        done = subprocess.run([os.environ["PERF"], "stat", "-x,", "-e", "instructions:u", "-o", f"{work}/count", os.environ["DRIVER"], f"{work}/deck", f"{work}/answers", "workers=1", "repeats=1"], capture_output=True, env={**os.environ, **knobs})
        if done.returncode:
            return math.nan
        return int(next(line for line in open(f"{work}/count") if "instructions" in line).split(",")[0])


def one(row):
    core = arms.circuit_of(row["circuit"]).core
    return row, [count(core, knobs) for knobs in ARMS]


if __name__ == "__main__":
    wanted = [row for row in arms.TABLE if len(sys.argv) < 3 or row["circuit"] in sys.argv[2:]]
    with concurrent.futures.ProcessPoolExecutor(6) as pool, open(sys.argv[1], "w") as out:
        out.write("circuit\tkind\ttoday\tground row\twith the parabola" + ("\tthe parabola alone" if len(ARMS) > 3 else ", no early end") + "\n")
        for row, found in pool.map(one, wanted):
            out.write("\t".join([row["circuit"], row["kind"], str(found[0])] + [f"{one / found[0]:.4f}" for one in found[1:]]) + "\n")
            out.flush()
