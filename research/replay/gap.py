#!/usr/bin/env python3
"""Where a run's time goes, part by part: the core with and without replay beside the testbed's `a-timed`, one core each.

    build/timed.sh python3 gap.py <vs-driver with its probe> <decks> [turns=9] [<case>...]     ($TESTBED_DATA: a-timed's cases)

Four sides take turns, their order reversed every turn: the core's loop publishing the updated point, the core with replay,
`a-timed`, and `a-timed` evaluating everything. The core's times are its probe's regions of a cold run, `a-timed`'s its own notes with
`profile=1`. The parts are matched as follows; what neither names is `rest`.

    evaluate   the core's evaluate (its test, packing, learning and carry with it)     test + evaluate
    assemble   assemble                                                                assemble
    linear     factor + solve                                                          held factors + held solves + exact
    step       step_control (publishing, the charges, the bound, the clock)            publish + bound
    set-up     plan, schedule, symbolic, stamp_linear                                  set-up

Prints medians and, for the two sides of the core, the median of the pairs' differences with their quartiles.
"""
import json
import os
import statistics
import subprocess
import sys
import tempfile

CASES = ["digital_pll", "caravel_clocking"]
DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
PROGRAM = os.environ.get("TESTBED_PROGRAM", os.path.join(DATA, "build", "testbed"))
PARTS = ("evaluate", "assemble", "linear", "step", "set-up", "rest", "whole")
CORE = {"evaluate": ("evaluate",), "assemble": ("assemble",), "linear": ("factor", "solve"), "step": ("step_control",), "set-up": ("plan", "schedule", "symbolic", "stamp_linear")}
TIMED = {"evaluate": ("test_s", "evaluate_s"), "assemble": ("assemble_s",), "linear": ("held_factor_s", "held_s", "exact_s"), "step": ("publish_s", "bound_s"), "set-up": ("setup_s",)}


def finish(parts, whole):
    parts["rest"] = whole - sum(parts.values())
    parts["whole"] = whole
    return parts


def core(driver, deck, *pins):
    with tempfile.TemporaryDirectory() as folder:
        out = os.path.join(folder, "out")
        subprocess.run([driver, deck, out, "workers=1", "repeats=1", "window=1", *pins], check=True, capture_output=True)
        rows = [line.split() for line in open(out)]
    regions = {row[1]: int(row[4]) / 1e6 for row in rows if row and row[0] == "region"}
    whole = next(int(row[1]) for row in rows if row and row[0] == "run_ns") / 1e6
    return finish({name: sum(regions.get(region, 0) for region in of) for name, of in CORE.items()}, whole)


def timed(case, *options):
    done = subprocess.run([PROGRAM, "tran", case, "ideas=a-timed", f"data={DATA}", "profile=1", *options], check=True, capture_output=True, text=True)
    notes = json.loads(done.stdout)["notes"]
    return finish({name: 1e3 * sum(notes.get(note, 0) for note in of) for name, of in TIMED.items()}, 1e3 * (notes["loop_s"] + notes["setup_s"]))


def main():
    driver, decks, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
    turns = next((int(word[6:]) for word in rest if word.startswith("turns=")), 9)
    print("load", open("/proc/loadavg").read().strip())
    for case in [word for word in rest if "=" not in word] or CASES:
        deck = os.path.join(decks, case + ".txt")
        sides = {"core, loop": lambda: core(driver, deck, "bypass=none", "published=updated"), "core, replay": lambda: core(driver, deck, "bypass=budget"),
                 "a-timed": lambda: timed(case), "a-timed, all": lambda: timed(case, "replay=none")}
        taken = {side: [] for side in sides}
        for turn in range(turns):
            for side in list(sides) if turn % 2 == 0 else reversed(list(sides)):
                taken[side].append(sides[side]())
        print(f"\n| `{case}`, ms | " + " | ".join(sides) + " | loop less replay (quartiles) | replay less a-timed |\n|" + "---|" * (len(sides) + 3))
        for part in PARTS:
            of = {side: [run[part] for run in runs] for side, runs in taken.items()}
            saved = [a - b for a, b in zip(of["core, loop"], of["core, replay"])]
            quarters = statistics.quantiles(saved, n=4)
            gap = statistics.median(a - b for a, b in zip(of["core, replay"], of["a-timed"]))
            print(f"| {part} | " + " | ".join(f"{statistics.median(values):.0f}" for values in of.values()) + f" | {quarters[1]:.0f} ({quarters[0]:.0f} to {quarters[2]:.0f}) | {gap:.0f} |", flush=True)
    print("load", open("/proc/loadavg").read().strip())


if __name__ == "__main__":
    main()
