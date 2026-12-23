#!/usr/bin/env python3
"""A session's memory kept between its runs, against a line written before the code.

    python3 memory.py counts <circuit-core-hotpath>                      faults, calls and bytes, on any machine
    python3 memory.py times <window-memory> <decks> [turns=7] [<case>...]    seconds, on a machine of its own

**The line (committed before the code and before any of these numbers).** `run.Memory` is made once, given to every run
as its allocator and settled between them. With glibc's defaults, on a shared runner of GitHub and on the reference
machine:

1. Faults. Six equal transients in one process, on each circuit of the hot-path gate, on 1 and on 2 workers: every run
   from the second on takes 0 page faults and calls the system's allocator at most 4 times.
2. Bytes. Every run's answer has the bytes of a run on the system's allocator alone.
3. Time, on the reference machine, alone, one worker: on every campaign case (ngspice's loop, from the operating point)
   the median over the turns of the last run's time, kept over fresh, is at most 1.02. One case over it is a fail.

What is counted is the calls that reach the system. What a run asks of `run.Memory` is counted beside it and stays under
the gate's own rule (twice the steps, at most two more requests): kept memory makes a request cheap, not absent.
Exit 0 when the parts asked for hold, 1 when not.
"""
import statistics
import subprocess
import sys

STRUCTURES = ["chain", "wired", "mesh", "sram", "ring", "ripple"]
CASES = ["ring_100", "logic_100", "sram_100", "sampler_100", "ring_1k", "logic_1k", "sram_1k", "sampler_1k",
         "tran_chain_10k", "logic_10k", "sram_10k", "ring_10k"]
REPEATS, CALLS_MAX, SLOWER_MAX = 6, 4, 1.02


def lines(*command):
    """The `key=value` lines of one process."""
    done = subprocess.run(command, capture_output=True, text=True, check=True)
    return [dict(field.split("=", 1) for field in line.split()) for line in done.stdout.splitlines()]


def counts(program):
    """Parts 1 and 2; returns what breaks them."""
    broken = []
    print("| Circuit | Workers | Faults a run, fresh | Faults a run, kept | Calls to the system a run, fresh | kept | Requests a run |")
    print("|---|---|---|---|---|---|---|")
    for structure in STRUCTURES:
        for workers in (1, 2):
            fresh, kept = (lines(program, structure, "tran", f"repeats={REPEATS}", f"workers={workers}", f"memory={mode}") for mode in ("fresh", "kept"))
            show = lambda rows, key: " ".join(row[key] for row in rows)
            print(f"| {structure} | {workers} | {show(fresh, 'faults')} | {show(kept, 'faults')} | {show(fresh, 'system')} | {show(kept, 'system')} | {kept[-1]['allocations']} |", flush=True)
            if any(int(row["faults"]) > 0 for row in kept[1:]) or any(int(row["system"]) > CALLS_MAX for row in kept[1:]):
                broken.append(f"{structure} on {workers}: faults or calls")
            if len({row["hash"] for row in fresh + kept}) != 1 or any(row["status"] != "complete" for row in fresh + kept):
                broken.append(f"{structure} on {workers}: bytes or status")
    return broken


def times(program, decks, turns, cases):
    """Part 3; returns what breaks it."""
    broken = []
    print("| Case | Fresh, ms | Kept, ms | Kept over fresh, median (least; most) |")
    print("|---|---|---|---|")
    for case in cases:
        taken = {"fresh": [], "kept": []}
        hashes = set()
        for turn in range(turns):
            for mode in ("fresh", "kept") if turn % 2 == 0 else ("kept", "fresh"):
                rows = lines(program, f"{decks}/{case}.txt", f"memory={mode}", "repeats=3")
                taken[mode].append(int(rows[-1]["ns"]))
                hashes |= {row["hash"] for row in rows}
        ratios = [kept / fresh for fresh, kept in zip(taken["fresh"], taken["kept"])]
        ratio = statistics.median(ratios)
        print(f"| `{case}` | {statistics.median(taken['fresh']) / 1e6:.2f} | {statistics.median(taken['kept']) / 1e6:.2f} | {ratio:.3f} ({min(ratios):.3f}; {max(ratios):.3f}) |", flush=True)
        if ratio > SLOWER_MAX:
            broken.append(f"{case}: {ratio:.3f}")
        if len(hashes) != 1:
            broken.append(f"{case}: bytes")
    return broken


def main():
    if sys.argv[1] == "counts":
        broken = counts(sys.argv[2])
    else:
        rest = sys.argv[4:]
        turns = next((int(word[6:]) for word in rest if word.startswith("turns=")), 7)
        broken = times(sys.argv[2], sys.argv[3], turns, [word for word in rest if "=" not in word] or CASES)
    print("FAILS: " + "; ".join(broken) if broken else "holds")
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
