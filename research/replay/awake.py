#!/usr/bin/env python3
"""Logic of which a drawn share is awake, for what replay does between nearly all asleep and nearly all awake (DECISIONS RB10).
Usage: awake.py <old vs-driver> <new vs-driver> [count=40] [seed=1]
Each circuit has 2,000 to 8,000 BSIM4 in rows of four inverters. A drawn share of the rows is switched, by one clock or each by one of
five whose edges do not meet; the others' inputs stand still. Its transistors lie row by row or shuffled, of one card a kind or of eight,
whose batches are smaller than a pack. Oracle: the bytes of the old program at one worker, against the new one's at one worker and
at three; beside them the instructions, new over old. Exits 1 where a byte differs or a run has no answer."""
import os
import random
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "coverage"))
from deck import Deck, fet  # noqa: E402  (first: it finds what `blocks` asks for)
from blocks import spread  # noqa: E402

PERIODS = (200e-12, 170e-12, 130e-12, 310e-12, 240e-12)


def draw(seed):
    r = random.Random(seed)
    d = Deck(f"drawn logic {seed}")
    share, clocks, cards, shuffled, rows = r.choice((0.1, 0.3, 0.5, 0.5, 0.65, 0.8, 0.95, 1.0)), r.choice((1, 5)), r.choice((1, 8)), r.random() < 0.5, r.randrange(250, 1000)
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    d.v("vdd", "vdd", "0", ("dc", 1.2))
    for k in range(clocks):
        d.v(f"vck{k}", f"ck{k}", "0", ("pulse", 0.0, 1.2, (20 + 13 * k) * 1e-12, 20e-12, 20e-12, 0.4 * PERIODS[k], PERIODS[k]))
    first = len(d.items)
    for row in range(rows):
        last = f"ck{r.randrange(clocks)}" if r.random() < share else r.choice(("0", "vdd"))
        for stage in range(4):
            out, wide = f"g{row}_{stage}", 1 + 0.1 * r.randrange(cards)
            fet(d, "pch", 0.8 * wide, out, last, "vdd", "vdd")
            fet(d, "nch", 0.4 * wide, out, last, "0", "0")
            last = out
    if shuffled:
        moved = d.items[first:]
        r.shuffle(moved)
        d.items[first:] = moved
    d.analysis = ("tran", 10e-12, 0.5e-9)
    return spread(d), f"{8 * rows:5} transistors, {share:4.2f} of the rows switched by {clocks} clocks, {cards} cards a kind, {'shuffled' if shuffled else 'row by row'}"


def run(program, text, workers, folder):
    with open(folder + "/deck.txt", "w") as f:
        f.write(text)
    done = subprocess.run(["perf", "stat", "-x,", "-e", "instructions:u", program, folder + "/deck.txt", folder + "/out", f"workers={workers}", "repeats=1", "bypass=budget"], capture_output=True, text=True)
    out = open(folder + "/out").read() if done.returncode == 0 else ""
    if "\nstatus complete" not in out:
        return 0, None
    return float(re.search(r"^(\d+),,instructions", done.stderr, re.M)[1]), [line for line in out.split("\n") if line.startswith(("steps", "row"))]


def main():
    old, new = sys.argv[1:3]
    options = dict(word.split("=") for word in sys.argv[3:])
    first, ratios, bad = int(options.get("seed", 1)), [], 0
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        for seed in range(first, first + int(options.get("count", 40))):
            deck, words = draw(seed)
            text = deck.core_text()
            a, b, c = run(old, text, 1, folder), run(new, text, 1, folder), run(new, text, 3, folder)
            verdict = "no answer" if None in (a[1], b[1], c[1]) else "same bytes" if a[1] == b[1] == c[1] else "BYTES DIFFER"
            bad += verdict != "same bytes"
            ratios.append(b[0] / a[0] if a[0] else float("nan"))
            print(f"{seed:4} {ratios[-1]:.4f} {verdict:12} {words}", flush=True)
    print(f"{len(ratios)} circuits, {bad} without the same bytes, instructions {min(ratios):.4f} to {max(ratios):.4f}")
    sys.exit(bad > 0)


main()
