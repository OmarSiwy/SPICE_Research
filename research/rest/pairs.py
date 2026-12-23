#!/usr/bin/env python3
"""The line of README.md: two probed drivers in turns, one worker, replay on.

    build/timed.sh python3 pairs.py <old vs-driver> <new vs-driver> <decks> [turns=9] <case>...

Sums the regions the line names (step_control, commit_snapshot, output, converge, and what no region holds). Every answer must have the
old one's bytes, without the times. Exit 1 where a sum is over 0.55 of the old or bytes differ; the whole runs are printed beside.
"""
import os
import statistics
import subprocess
import sys
import tempfile

NAMED = ("step_control", "commit_snapshot", "output", "converge", "outside")


def run(driver, deck):
    with tempfile.TemporaryDirectory() as folder:
        out = os.path.join(folder, "out")
        subprocess.run([driver, deck, out, "workers=1", "repeats=1", "bypass=budget"], check=True, capture_output=True)
        rows = [line.split() for line in open(out)]
    regions = {row[1]: int(row[4]) / 1e6 for row in rows if row and row[0] == "region"}
    whole = next(int(row[1]) for row in rows if row and row[0] == "run_ns") / 1e6
    regions["outside"] = whole - sum(regions.values())
    regions["whole"] = whole
    return regions, [row for row in rows if row and row[0] in ("status", "steps", "iterations", "row")]


def main():
    old, new, decks, rest = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4:]
    turns = next((int(word[6:]) for word in rest if word.startswith("turns=")), 9)
    median, broken = statistics.median, []
    print("| Case | " + " | ".join(NAMED) + " | sum, ms: old, new | new over old (least; most) | whole, ms: old, new | old over new (least; most) |\n|" + "---|" * (len(NAMED) + 5))
    for case in [word for word in rest if "=" not in word]:
        taken, answers = ([], []), []
        for turn in range(turns):
            for side in (0, 1) if turn % 2 == 0 else (1, 0):
                regions, answer = run((old, new)[side], os.path.join(decks, case + ".txt"))
                taken[side].append(regions)
                answers.append(answer)
        if any(answer != answers[0] for answer in answers):
            broken.append(f"{case}: bytes differ")
        both = lambda name: ", ".join(f"{median(r[name] for r in side):.1f}" for side in taken)
        sums = [[sum(r[name] for name in NAMED) for r in side] for side in taken]
        part = [b / a for a, b in zip(*sums)]
        gain = [a["whole"] / b["whole"] for a, b in zip(*taken)]
        if median(part) > 0.55:
            broken.append(f"{case}: {median(part):.2f} of the old")
        spread = lambda v: f"{median(v):.2f} ({min(v):.2f}; {max(v):.2f})"
        print(f"| `{case}` | " + " | ".join(both(name) for name in NAMED) + f" | {median(sums[0]):.1f}, {median(sums[1]):.1f} | {spread(part)} | {both('whole')} | {spread(gain)} |", flush=True)
    print("part 1 and the bytes: " + ("hold" if not broken else "FAIL: " + "; ".join(broken)))
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
