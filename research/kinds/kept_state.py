#!/usr/bin/env python3
"""Replay beside dividers that switch (README.md, "Replay beside a model that keeps state").   python3 kept_state.py       environment as arms.py's"""
import multiprocessing
import os
import re
import subprocess
import tempfile

import numpy as np

import arms

DECKS = ("logic_1k_flipflop", "logic_1k", "ring_1k", "sram_1k", "sampler_1k", "tran_post_2k", "digital_pll")
SETTINGS = [.999 + .002 * k / 19 for k in range(20)]


def deck_of(name):
    """A deck's text; the flip-flop's is not in circuits.tsv, for it has no reference."""
    if name == "logic_1k_flipflop":
        return open(os.path.join(arms.COVERAGE, "decks", name + ".tran.txt")).read()
    return arms.circuit_of(name).core


def divided(core, swings):
    """`core` with two dividers: the first clocked by the node `swings`, the second by the first."""
    watched = re.search(r"^watch (.*)$", core, re.M)[1].split()
    beside = [n for n in watched if n != swings][:2]
    first = re.search(r"^(?!node)\S+ .*$", core, re.M)[0]
    tran = re.search(r"^tran .*$", core, re.M)[0]
    core = core.replace(first, "node half\nnode quarter\n" + first, 1)
    core = core.replace(tran, f"toggle {swings} half\ntoggle half quarter\nc half {beside[0]} 2e-15\nc quarter {beside[1]} 2e-15\n{tran}", 1)
    return core.replace("watch " + " ".join(watched), "watch " + " ".join([*watched[:60], "half", "quarter"]))


def run(job):
    core, arm, setting = job
    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
        deck, answers = os.path.join(work, "deck"), os.path.join(work, "answers")
        open(deck, "w").write(core)
        moved = [f"accuracy.{k}={v * setting:.12g}" for k, v in arms.DEFAULTS.items()]
        subprocess.run([arms.DRIVER, deck, answers, "workers=1", "repeats=1", *moved, *arms.ARMS[arm]], check=True, capture_output=True)
        out = arms.compare.parse_core(open(answers).read())
    assert out["status"] == "complete", out["status"]
    return np.array(out["rows"]), (out["steps"]["accepted"], out["steps"]["rejected"])


def flips(column):
    high = column > .5
    return int((high[1:] != high[:-1]).sum())


def largest(pool, core):
    """The arms' largest difference over the settings, whether their steps agree, and the rows of one run."""
    got = pool.map(run, [(core, a, s) for s in SETTINGS for a in "BC"], 1)
    same = all(b[1] == c[1] and np.array_equal(b[0][:, 0], c[0][:, 0]) for b, c in zip(got[::2], got[1::2]))
    apart = max(np.abs(b[0][:, 1:] - c[0][:, 1:]).max() if b[0].shape == c[0].shape else np.inf for b, c in zip(got[::2], got[1::2]))
    return apart, same, got


def main():
    with multiprocessing.Pool(arms.JOBS) as pool:
        for name in DECKS:
            core = deck_of(name)
            if name == "logic_1k_flipflop":
                out = re.search(r"^toggle \S+ (\S+)$", core, re.M)[1]
                watched = re.search(r"^watch (.*)$", core, re.M)[1]
                core = core.replace("watch " + watched, "watch " + " ".join([*[n for n in watched.split() if n != out][:60], out]))
                alone, given, outputs = None, core, 1
            else:
                alone, _, got = largest(pool, core)
                rows = got[0][0]
                watched = re.search(r"^watch (.*)$", core, re.M)[1].split()
                swings = watched[max(range(len(watched)), key=lambda k: flips(rows[:, 1 + k]))]
                given, outputs = divided(core, swings), 2
            apart, same, got = largest(pool, given)
            switched = [min(flips(g[0][:, -1 - k]) for g in got) for k in range(outputs)][::-1]
            holds = same and min(switched) >= 1 and (apart < 1e-6 or alone is not None and apart <= 2 * alone)
            without = "" if alone is None else f", without dividers {1e6 * alone:.3f}"
            print(f"{name:18} {'holds' if holds else 'MISSES'}: same steps {same}, the outputs switch {switched} times, arms at most {1e6 * apart:.3f} uV apart{without}", flush=True)


if __name__ == "__main__":
    main()
