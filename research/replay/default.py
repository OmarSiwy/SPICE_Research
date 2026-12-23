#!/usr/bin/env python3
"""Whole runs with the default against `bypass=none`, and the floor (README.md, "Chosen by itself", parts 2 and 3).

    build/timed.sh python3 default.py <window-memory> <decks> [turns=15] cases [<case>...]
    build/timed.sh python3 default.py <window-memory> <decks> [turns=15] floor

One worker, the machine alone, three runs a process on kept memory of which the last counts, the sides in turns. `cases` compares the
planner's own choice with `bypass=none`; `floor` the pins, on circuits of some 200, 350, 500 and 700 transistors. Exit 1 where the median of the
pairs' ratios says that one is slower than 1.03; `floor` prints the least size from which none is.
"""
import os
import statistics
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "vs-ngspice"))
import compare as c  # noqa: E402

CASES = ["tran_chain_1k", "tran_post_2k", "ring_1k", "logic_1k", "sram_1k", "sampler_1k", "logic_1k_t50", "sampler_1k_t50", "logic_1k_rc",
         "mesh_600", "tran_chain_10k", "logic_10k", "sram_10k", "ring_10k", "digital_pll", "caravel_clocking", "digital_pll_use", "caravel_clocking_use"]
KINDS = {
    "chain": (lambda n: c.chain(n, True), (100, 175, 250, 350)),
    "ring": (c.rings, (4, 7, 10, 13)),
    "logic": (lambda n: c.logic(12, n), (5, 9, 13, 18)),
    "sram": (lambda n: c.sram(16, n), (2, 3, 5, 7)),
    "sampler": (c.sampler, (8, 14, 20, 27)),
}
SLOWER_MAX = 1.03


def last_run(program, deck, *pins):
    done = subprocess.run([program, deck, "repeats=3", *pins], capture_output=True, text=True, check=True)
    return dict(field.split("=", 1) for field in done.stdout.splitlines()[-1].split())


def pairs(program, deck, sides, turns):
    taken, last = ([], []), [None, None]
    for turn in range(turns):
        for side in (0, 1) if turn % 2 == 0 else (1, 0):
            last[side] = last_run(program, deck, *sides[side])
            taken[side].append(int(last[side]["ns"]) / 1e6)
    return taken, last


def row(name, size, taken, last):
    gains = [none / own for none, own in zip(*taken)]
    share = int(last[1]["evaluations"]) / max(1, int(last[0]["evaluations"]))
    print(f"| `{name}` | {size} | {statistics.median(taken[0]):.2f} | {statistics.median(taken[1]):.2f} | {statistics.median(gains):.2f}x ({min(gains):.2f}; {max(gains):.2f}) | {share:.0%} |", flush=True)
    return statistics.median(gains)


def main():
    program, decks, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
    turns = next((int(word[6:]) for word in rest if word.startswith("turns=")), 15)
    words = [word for word in rest if "=" not in word]
    size_of = lambda path: sum(line.startswith("m ") for line in open(path))
    print("| Case | Transistors | `bypass=none`, ms | Replay, ms | None over replay, median (least; most) | Woken |\n|---|---|---|---|---|---|")
    slower, sizes = [], []
    if words[0] == "cases":
        for case in words[1:] or CASES:
            path = os.path.join(decks, case + ".txt")
            gain = row(case, size_of(path), *pairs(program, path, (["bypass=none"], []), turns))
            if gain < 1 / SLOWER_MAX:
                slower.append(f"{case} {gain:.2f}x")
        print("part 2: " + ("holds" if not slower else "FAILS on " + ", ".join(slower)))
        return 1 if slower else 0
    for kind, (make, numbers) in KINDS.items():
        for number in numbers:
            path = os.path.join(decks, f"floor_{kind}_{number}.txt")
            open(path, "w").write(c.with_analysis(make(number), ("tran", 10e-12, 2e-9)).core_text())
            size = size_of(path)
            sizes.append(size)
            if row(f"{kind}, {size}", size, *pairs(program, path, (["bypass=none"], ["bypass=budget"]), turns)) < 1 / SLOWER_MAX:
                slower.append(size)
    print(f"slower than {SLOWER_MAX} at: {sorted(slower) or 'none'}; none is from {min(size for size in sizes if not slower or size > max(slower)) if not slower or max(sizes) > max(slower) else 'no size here'} transistors")
    return 0


if __name__ == "__main__":
    sys.exit(main())
