#!/usr/bin/env python3
"""Every region of a whole run, one worker: what `../replay/gap.py` sums up as "step", "rest" and the others.

    python3 regions.py <vs-driver with its probe> <decks> [turns=9] [pins="bypass=budget"] <case>...

One run a process, a cold one, medians over the turns; `calls` as the probe counts them; `outside` is what no region holds.
"""
import os
import statistics
import subprocess
import sys
import tempfile


def run(driver, deck, pins):
    with tempfile.TemporaryDirectory() as folder:
        out = os.path.join(folder, "out")
        subprocess.run([driver, deck, out, "workers=1", "repeats=1", *pins], check=True, capture_output=True)
        rows = [line.split() for line in open(out)]
    regions = {row[1]: (int(row[4]) / 1e6, int(row[2])) for row in rows if row and row[0] == "region"}
    whole = next(int(row[1]) for row in rows if row and row[0] == "run_ns") / 1e6
    regions["outside"] = (whole - sum(ms for ms, _ in regions.values()), 0)
    regions["whole"] = (whole, 1)
    return regions


def main():
    driver, decks, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
    turns = next((int(word[6:]) for word in rest if word.startswith("turns=")), 9)
    pins = next((word[5:].split() for word in rest if word.startswith("pins=")), ["bypass=budget"])
    names = [word for word in rest if not word.startswith(("turns=", "pins="))]
    model = next(line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name"))
    print(f"{model}; load {os.getloadavg()[0]:.2f}; {' '.join(pins)}\n")
    taken = {case: [] for case in names}
    for _ in range(turns):
        for case in names:
            taken[case].append(run(driver, os.path.join(decks, case + ".txt"), pins))
    print("| Region, ms (calls) | " + " | ".join(f"`{case}`" for case in names) + " |\n|" + "---|" * (len(names) + 1))
    order = [name for name in taken[names[0]][0]]
    for name in order:
        cells = [[r.get(name, (0, 0)) for r in taken[case]] for case in names]
        if max(statistics.median(ms for ms, _ in cell) for cell in cells) >= 0.05:
            print(f"| {name} | " + " | ".join(f"{statistics.median(ms for ms, _ in cell):.1f} ({cell[0][1]})" for cell in cells) + " |")
    return 0


if __name__ == "__main__":
    sys.exit(main())
