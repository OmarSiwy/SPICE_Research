#!/usr/bin/env python3
"""Replay's whole run against the loop's, one worker, alone on the machine: the line on `held` and `main` in README.md.

    build/timed.sh python3 times.py <window-memory> <decks> [turns=11] [<case>...]

Every process runs three times on kept memory and its last run counts; the two sides alternate, their order reversed every
turn. The loop publishes ngspice's point, as a caller gets it without the pin. Exit 0 when it holds.
"""
import statistics
import subprocess
import sys

CASES = ["ring_100", "logic_100", "sram_100", "sampler_100", "ring_1k", "logic_1k", "sram_1k", "sampler_1k",
         "tran_chain_10k", "logic_10k", "sram_10k", "ring_10k", "digital_pll", "caravel_clocking"]
ASKED, SLOWER_MAX = {"tran_chain_10k": 1.5, "logic_10k": 1.4, "digital_pll": 1.4, "ring_10k": 1.15}, 1.03


def last_run(program, deck, *pins):
    done = subprocess.run([program, deck, "repeats=3", "window=1", *pins], capture_output=True, text=True, check=True)
    return dict(field.split("=", 1) for field in done.stdout.splitlines()[-1].split())


def main():
    program, decks, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
    turns = next((int(word[6:]) for word in rest if word.startswith("turns=")), 11)
    pins, broken = {"loop": ["bypass=none"], "replay": ["bypass=budget"]}, []
    print("| Case | Loop, ms | Replay, ms | Loop over replay, median (least; most) | Evaluations, loop; replay |")
    print("|---|---|---|---|---|")
    for case in [word for word in rest if "=" not in word] or CASES:
        taken, last = {side: [] for side in pins}, {}
        for turn in range(turns):
            for side in pins if turn % 2 == 0 else reversed(pins):
                last[side] = last_run(program, f"{decks}/{case}.txt", *pins[side])
                taken[side].append(int(last[side]["ns"]) / 1e6)
        gains = [loop / replay for loop, replay in zip(taken["loop"], taken["replay"])]
        gain = statistics.median(gains)
        if gain < ASKED.get(case, 0) or gain < 1 / SLOWER_MAX:
            broken.append(f"{case}: {gain:.2f}x")
        print(f"| `{case}` | {statistics.median(taken['loop']):.2f} | {statistics.median(taken['replay']):.2f} | {gain:.2f}x ({min(gains):.2f}; {max(gains):.2f}) | {int(last['loop']['evaluations']):,}; {int(last['replay']['evaluations']):,} |", flush=True)
    print("the line: " + ("hold" if not broken else "FAIL on " + ", ".join(broken)))
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
