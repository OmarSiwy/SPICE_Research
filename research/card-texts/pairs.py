#!/usr/bin/env python3
"""Two builds of `vs-driver` on one card, in turns: today's images and those from another compiler's texts.

    python3 -I research/card-texts/pairs.py <today's vs-driver> <the texts'> <folder of decks> <deck,...> [turns=5]

A turn is a process a side, two runs in it, of which the second counts (the first opens the card and has the driver compile the images); today's
stands in every turn twice, and its copy says what the clock is worth. Through `timed.sh`. A line a deck: the steps of both, how far the answers are apart
in tenths of Newton's tolerance (`reltol` 1e-3, `vntol` 1e-6), and the medians. A pair beside another program on the card is marked and does not count."""
import os
import statistics
import subprocess
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "campaign", "card"))
import clocks  # noqa: E402


def others():
    """Programs that compute on the card now."""
    return subprocess.run(["nvidia-smi", "--query-compute-apps=pid,name", "--format=csv,noheader"], capture_output=True, text=True).stdout.split("\n")[:-1]


def main():
    today, texts, folder, decks, *words = sys.argv[1:]
    turns = int(dict(word.split("=") for word in words).get("turns", 5))
    sides = {"today": today, "texts": texts, "copy": today}
    for deck in decks.split(","):
        took, firsts, steps, rows, marked = {side: [] for side in sides}, {side: [] for side in sides}, {}, {}, 0
        for turn in range(turns):
            order, seen, turned = list(sides), others(), {}
            for side in order[turn % 3:] + order[:turn % 3]:
                times, steps[side], _, path = clocks.ran(sides[side], folder, deck, 4, 2, clocks.CARD)
                if times is None:
                    sys.exit(f"{deck}, {side}: {steps[side]}")
                turned[side], rows[side] = times, clocks.table_of(path)
                seen += others()
            if seen:
                marked += 1
                print(f"  {deck}, turn {turn}: beside {sorted(set(seen))}, does not count", flush=True)
                continue
            for side, times in turned.items():
                took[side].append(times[1])
                firsts[side].append(times[0])
        if marked == turns:
            print(f"{deck}: no turn counts", flush=True)
            continue
        when = max((abs(x[0] - y[0]) / y[0] for x, y in zip(rows["today"], rows["texts"]) if y[0]), default=0)
        apart = max((abs(a - b) / (1e-3 * max(abs(a), abs(b)) + 1e-6) * 10 for x, y in zip(rows["today"], rows["texts"]) for a, b in zip(x[1:], y[1:])), default=float("nan"))
        ratio = lambda side, of: statistics.median(b / a for a, b in zip(of["today"], of[side]))
        print(f"{deck}: today {steps['today']}, texts {steps['texts']}; {len(rows['today'])} and {len(rows['texts'])} points, their times {when:.1e} apart, at most {apart:.3g} tenths of the tolerance apart; "
              f"{statistics.median(took['today']) * 1e3:.1f} ms today, texts {ratio('texts', took):.3f} of it, the copy {ratio('copy', took):.3f}; first runs {statistics.median(firsts['today']) * 1e3:.0f} ms, {ratio('texts', firsts):.3f}; {turns - marked} turns", flush=True)


main()
