#!/usr/bin/env python3
"""Replay beside dividers that switch (README.md, "Replay beside a model that keeps state").

    python3 kept_state.py look      how often each divider switches, with every transistor evaluated: nothing of replay is run
    python3 kept_state.py           the judged runs                                             environment as arms.py's
"""
import multiprocessing
import os
import re
import subprocess
import sys
import tempfile

import numpy as np

import arms

# Each deck and how many times its own length it runs: a divider's output has a time constant of 1 ns, and has to follow.
DECKS = {"logic_1k_flipflop": 4, "logic_1k": 8, "ring_1k": 8, "sram_1k": 16, "sampler_1k": 8, "tran_post_2k": 8, "digital_pll": 12, "mesh_600": 16}
SETTINGS = [.999 + .002 * k / 19 for k in range(20)]


def deck_of(name):
    """A deck's text, as many times its length; the flip-flop's is not in circuits.tsv, for it has no reference."""
    core = open(os.path.join(arms.COVERAGE, "decks", name + ".tran.txt")).read() if name == "logic_1k_flipflop" else arms.circuit_of(name).core
    word, step, end, *own = re.search(r"^tran .*$", core, re.M)[0].split()
    longest = float(own[0]) if own else min(float(step), float(end) / 50)
    return re.sub(r"^tran .*$", f"tran {step} {float(end) * DECKS[name]!r} {longest!r}", core, flags=re.M)


def divided(core, swings):
    """`core` with two dividers: the first clocked by the node `swings`, the second by the first; each pulls a node of the circuit through 20 kohm."""
    watched = re.search(r"^watch (.*)$", core, re.M)[1].split()
    beside = [n for n in watched if n != swings][:2]
    first = re.search(r"^(?!node)\S+ .*$", core, re.M)[0]
    tran = re.search(r"^tran .*$", core, re.M)[0]
    core = core.replace(first, "node half\nnode quarter\n" + first, 1)
    core = core.replace(tran, f"toggle {swings} half\ntoggle half quarter\nr half {beside[0]} 20000\nr quarter {beside[1]} 20000\n{tran}", 1)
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
    same = all(b[1] == c[1] and b[0].shape == c[0].shape and np.abs(b[0][:, 0] - c[0][:, 0]).max() < 1e-15 for b, c in zip(got[::2], got[1::2]))
    apart = max(np.abs(b[0][:, 1:] - c[0][:, 1:]).max() if b[0].shape == c[0].shape else np.inf for b, c in zip(got[::2], got[1::2]))
    return apart, same, got


def prepared(name):
    """The deck without dividers (the flip-flop's: its output held at 0 V, where it starts), the deck with, and how many outputs end its watch list."""
    core = deck_of(name)
    watched = re.search(r"^watch (.*)$", core, re.M)[1].split()
    if name == "logic_1k_flipflop":
        out = re.search(r"^toggle \S+ (\S+)$", core, re.M)[1]
        core = core.replace("watch " + " ".join(watched), "watch " + " ".join([*[n for n in watched if n != out][:60], out]))
        return re.sub(r"^toggle \S+ (\S+)$", r"vdc \1 0 0.0", core, flags=re.M), core, 1
    rows = run((core, "B", 1.))[0]
    rises = lambda k: int(((rows[1:, 1 + k] > .5) & (rows[:-1, 1 + k] <= .5)).sum())
    return core, divided(core, watched[max(range(len(watched)), key=rises)]), 2


def look(name):
    _, given, outputs = prepared(name)
    rows, counts = run((given, "B", 1.))
    return f"{name:18} {counts[0]} steps, the outputs switch {[flips(rows[:, -1 - k]) for k in range(outputs)][::-1]} times"


def main():
    with multiprocessing.Pool(arms.JOBS) as pool:
        if sys.argv[1:] == ["look"]:
            return print(*pool.imap(look, DECKS, 1), sep="\n")
        for name in DECKS:
            core, given, outputs = prepared(name)
            alone = largest(pool, core)[0]
            apart, same, got = largest(pool, given)
            switched = [min(flips(g[0][:, -1 - k]) for g in got) for k in range(outputs)][::-1]
            holds = same and min(switched) >= 1 and (apart < 1e-6 or apart <= 2 * alone)
            print(f"{name:18} {'holds' if holds else 'MISSES'}: same steps {same}, the outputs switch {switched} times, arms at most {1e6 * apart:.3f} uV apart, without dividers {1e6 * alone:.3f}", flush=True)


if __name__ == "__main__":
    main()
