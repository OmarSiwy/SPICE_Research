#!/usr/bin/env python3
"""Replay on one worker and on two, each on a real core of its own: the bits, and which part does not scale.

    python3 cores.py <vs-driver with its probe> <decks> [turns=9] <case>...        (cores.sh, on one of GitHub's runners)

The loop and replay, one worker and two, take turns. The answers and the counts of two workers must be one worker's, byte for byte;
exit 1 when they are not. Of each part (`gap.py`'s) the medians, and the median of the pairs' ratios, one worker over two: 2 is
a part that scales, 1 one that does not. A shared machine: the ratios are indicative, the bits are not.
"""
import os
import statistics
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import gap  # noqa: E402

SIDES = {"loop": ("bypass=none", "published=updated"), "replay": ("bypass=budget",)}


def real_cores():
    """One processor of every core, then the others."""
    first, later, seen = [], [], set()
    for cpu in sorted(os.sched_getaffinity(0)):
        at = f"/sys/devices/system/cpu/cpu{cpu}/topology/thread_siblings_list"
        core = open(at).read().strip() if os.path.exists(at) else str(cpu)
        (later if core in seen else first).append(cpu)
        seen.add(core)
    return first, later


def run(driver, deck, workers, pins):
    first, later = real_cores()
    with tempfile.TemporaryDirectory() as folder:
        out = os.path.join(folder, "out")
        subprocess.run(["taskset", "-c", ",".join(str(cpu) for cpu in (first + later)[:workers]), driver, deck, out, f"workers={workers}", "repeats=1", "window=1", *pins], check=True, capture_output=True)
        rows = [line.split() for line in open(out)]
    regions = {row[1]: int(row[4]) / 1e6 for row in rows if row and row[0] == "region"}
    whole = next(int(row[1]) for row in rows if row and row[0] == "run_ns") / 1e6
    answer = [row for row in rows if row and row[0] in ("status", "steps", "iterations", "row")]
    return gap.finish({name: sum(regions.get(region, 0) for region in of) for name, of in gap.CORE.items()}, whole), answer


def main():
    driver, decks, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
    turns = next((int(word[6:]) for word in rest if word.startswith("turns=")), 9)
    model = next(line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name"))
    print(f"{model}; {len(real_cores()[0])} real cores; load {os.getloadavg()[0]:.2f}", flush=True)
    differ = 0
    for case in [word for word in rest if "=" not in word]:
        ways = [(side, workers) for side in SIDES for workers in (1, 2)]
        taken, answers = {way: [] for way in ways}, {}
        for turn in range(turns):
            for way in ways if turn % 2 == 0 else reversed(ways):
                parts, answer = run(driver, os.path.join(decks, case + ".txt"), way[1], SIDES[way[0]])
                taken[way].append(parts)
                if answers.setdefault(way[0], answer) != answer:
                    differ += 1
                    print(f"{case}, {way[0]}, {way[1]} workers: BITS DIFFER")
        print(f"\n| `{case}` | loop on 1, ms | on 2 | 1 over 2 | replay on 1, ms | on 2 | 1 over 2 |\n|---|---|---|---|---|---|---|")
        for part in gap.PARTS:
            text = ""
            for side in SIDES:
                one, two = ([run_[part] for run_ in taken[(side, workers)]] for workers in (1, 2))
                text += f" {statistics.median(one):.0f} | {statistics.median(two):.0f} | {statistics.median(a / b if b > 0 else 0 for a, b in zip(one, two)):.2f} |"
            print(f"| {part} |{text}", flush=True)
    print("\nbits: " + ("equal on one worker and on two, in every turn" if not differ else f"DIFFER {differ} times"))
    return 1 if differ else 0


if __name__ == "__main__":
    sys.exit(main())
