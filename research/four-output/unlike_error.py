#!/usr/bin/env python3
"""What the trial of line D adds to the error where no two transistors are alike, in pairs of runs (KILL.md, line D).

Usage: unlike_error.py <circuit-spice with trial.patch> [settings, 60] [curve: line E's parabola too]    (needs numpy)
Per circuit: the error of the trial over that of the same program without it, rms and worst over some 30 nodes at the run's own points, against a run at a sixteenth of the step; its standard error from twenty blocks; evaluations and instructions of both."""
import concurrent.futures
import os
import random
import re
import subprocess
import sys
import tempfile

import numpy as np

import rules

SIZED = "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/sized"
GROUND = {"FOUR_GROUND": "1", "FOUR_CERTIFY": "1"}
KNOBS = {"plain": {}, "trial": {**GROUND, **({"FOUR_CURVE": "1"} if "curve" in sys.argv else {})}}
DEFAULTS = {"reltol": 1e-3, "vntol": 1e-6, "abstol": 1e-12, "chgtol": 1e-14}


def unlike_cells(count, seed):
    dice = random.Random(seed)
    text = rules.decks.judges.cell(rf="0.7").split("\n")
    head, body = [line for line in text if line.startswith((".model", "v"))], [line for line in text if line and not line.startswith((".model", "v"))]
    shared = {"0", "vdd", "s", "rn", "lp", "ln", "bias"}
    out = list(head)
    for cell in range(count):
        for line in body:
            words = line.split()
            many = 5 if words[0][0] == "m" else 3
            words = [f"{words[0]}_{cell}"] + [w if w in shared else f"{w}_{cell}" for w in words[1:many]] + words[many:]
            out.append(re.sub(r"w=([0-9.]+)u", lambda found: f"w={float(found[1]) * dice.uniform(0.9, 1.1):.5f}u", " ".join(words)))
    return "\n".join(out) + "\n"


def cases():
    amplifier = rules.decks.flat
    nodes = [f"v(d{i})" for i in range(0, 600, 20)] + ["v(out)"]
    yield "amplifier, 600 unlike, 0.1 V", amplifier(600, 0.1, 1), 5e-11, 5e-8, nodes
    yield "amplifier, 600 unlike, 0.4 V", amplifier(600, 0.4, 2), 5e-11, 5e-8, nodes
    yield "amplifier, 600 unlike, 50 steps", amplifier(600, 0.1, 3), 2e-10, 5e-8, nodes
    cells = unlike_cells(100, 4)
    names = sorted({f"v({w})" for line in cells.split("\n") if line.startswith("m") for w in line.split()[1:5] if w.endswith(("_0", "_33", "_66", "_99"))})
    yield "Gilbert cells, 100 unlike", cells, 5e-11, 5e-8, names
    tree = "\n".join(line for line in open(f"{SIZED}/tran_clock_tree_unlike_1000.sp").read().split("\n")[1:] if not line.startswith((".save", ".tran", ".meas", ".options", ".end", "*"))) + "\n"
    found = sorted({line.split()[1] for line in tree.split("\n") if line.startswith("mn_")})
    yield "clock tree, 1,000 unlike", tree, 1e-11, 2.4e-9, [f"v({w})" for w in found[:: max(1, len(found) // 30)]]


def run(program, deck, options, step, end, knobs):
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        with open(f"{folder}/d.cir", "w") as file:
            file.write(f"trial\n{deck}{options}.tran {step:.12g} {end:.12g} 0 {step:.12g}\n.end\n")
        done = subprocess.run([program, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, text=True, timeout=1800, env={**os.environ, "FOUR_KEPT": "save", "FOUR_COUNTS": "1", **knobs})
        names, rows = rules.read_raw(f"{folder}/o.raw")
    rows = rows[np.concatenate([[True], np.diff(rows[:, 0]) > 0])]
    counts = re.search(r"accepted=(\d+) rejected=(\d+) iterations=(\d+) evaluations=(\d+)", done.stderr)
    return rows, [int(one) for one in counts.groups()]


def main():
    program, settings = sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 60
    scales = [0.999 + 0.002 * k / (settings - 1) for k in range(settings)]
    for name, deck, step, end, nodes in cases():
        save = "".join(".save " + " ".join(nodes[at:at + 8]) + "\n" for at in range(0, len(nodes), 8))
        turns = rules.corners(deck, end)
        fine, _ = run(program, deck, rules.CAREFUL + save, step / 16, end, {})

        def one(job):
            scale, knobs = job
            moved = ".options " + " ".join(f"{key}={value * scale:.12g}" for key, value in DEFAULTS.items()) + "\n"
            rows, counts = run(program, deck, moved + save, step, end, KNOBS[knobs])
            away = rows[:, 1:] - rules.curve(fine[:, 0], fine[:, 1:], rows[:, 0], turns)
            return np.sqrt((away ** 2).mean()), abs(away).max(), counts

        with concurrent.futures.ThreadPoolExecutor(6) as pool:
            found = list(pool.map(one, [(scale, knobs) for scale in scales for knobs in KNOBS]))
        plain, trial = found[0::2], found[1::2]
        text = []
        for at, what in enumerate(("rms", "worst")):
            base = np.mean([one[at] for one in plain])
            apart = np.array([(b[at] - a[at]) / base for a, b in zip(plain, trial)])
            blocks = apart[: settings // 20 * 20].reshape(20, -1).mean(axis=1)
            text.append(f"{what} {1 + apart.mean():.4f} +- {blocks.std(ddof=1) / 20 ** 0.5:.4f} of {base * 1e3:.4f} mV")
        print(f"{name:34} {'; '.join(text)}; steps, refused, iterations, evaluations {plain[settings // 2][2]} and {trial[settings // 2][2]}", flush=True)


if __name__ == "__main__":
    main()
