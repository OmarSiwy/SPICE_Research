"""How many harmonics a small signal or a noise about a period takes where nobody has said it: `.pnoise` and `.pac` at the
options a deck has, against 256 harmonics.

Usage: python3 settled.py <circuit-spice> <the same with room for 256 harmonics> <circuit-spice before the change> [<part of a circuit's name>...]
Each with every model. The second is a throw-away build: `samples_max` 1025 in `src/solver/steady/spectral.zig`, `harmonics_max` 256 in
`src/text/control/periodic.zig`.

The program asks twice. It solves the first, the middle and the last frequency of the sweep (until 26 December 2026 the middle
alone) with half of its 32 harmonics and with all of them, and doubles them from there until the answer moves by less than a thousandth, up to 100, the most there are; then the sweep runs
at that number. Who types a number gets it, and a warning by the same comparison.

The line, set on 25 December 2026 before it was built, on the 18 circuits of `rough.py` and its ten others:
1. `.pnoise`: the output's noise lies within 1e-2 of its truth at every frequency of a sweep over four decades up to the
   clock, or the program says that it does not, by a number within four times of how far it is off.
2. The cost, by instructions, is at most three times that of the program before on the median of the circuits.
3. Where 32 harmonics were enough no byte changes.
4. `.pac`, a line of the author's: the sidebands from -3 to 3 of every node within 2e-3 of the largest of them, or a number
   within four times.
The first run was stopped after nine rows: the script took the last letter of `100meg` for giga and swept to a thousand times
the clock. A clock is read by `hertz_of` now, `meg` as 1e6 and `g` as 1e9, which are the two the circuits have. The line is as
it was. The second run, `settled-1.txt`: held, 21 circuits of 28 with a truth, cost 2.30 on the median.
The third run's line, set on 26 December 2026 before the rule asked at the ends as well; a stranger had found six sweeps right in
the middle and 3 to 61% off at an end, in silence. Asked at three frequencies, each node by its own largest sideband, and a typed
number as a chosen one:
5. The 28 circuits as above, with the cost at most four times on the median. No byte moves where 32 stay.
6. The stranger's 36 answers of nine linear circuits, `middle.py`, and twelve of `accident.py`: none silent that is over a
   hundredth off, but those whose period itself is wrong, for a pulse stands between the samples: a check of the period is to
   tell them, on a branch of its own.
A card whose period more harmonics do not find is told so without a number, and counts as told.
Held, `settled-2.txt`, on b7828d88 against main of gate 135: cost 3.35 on the median, 31.4 at the most. Of the stranger's 48 answers and twelve about three tanks more none is
silent over a hundredth: where a pulse stands between the samples the check of the period (P15) says so.
Missed is recorded as missed. A circuit whose period 256 harmonics do not find is named and counts for nothing.
"""
import concurrent.futures
import os
import re
import statistics
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from rough import CIRCUITS, SECOND, hertz_of, tables  # noqa: E402

TOLD = re.compile(r"about ([0-9.e+-]+) of (itself|the largest)")
PERF = os.environ.get("PERF", "perf")


def run(program, text, counted=False):
    """The plots of a deck, what was said, its instructions, and the bytes of its table."""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        deck, raw = f"{folder}/d.cir", f"{folder}/o.raw"
        with open(deck, "w") as file:
            file.write(text)
        command = [program, deck, f"out={raw}", "format=raw", "threads=1"]
        done = subprocess.run([PERF, "stat", "-x,", "-e", "instructions:u", *command] if counted else command, capture_output=True, text=True, timeout=3000)
        plots = tables(raw) if os.path.exists(raw) else []
        data = open(raw, "rb").read().split(b"Plotname:", 1)[-1] if os.path.exists(raw) else b""
    count = next((int(line.split(",")[0]) for line in done.stderr.splitlines() if "instructions" in line and line[0].isdigit()), 0)
    return plots, done.stdout + done.stderr, count, data


def answer(plots, kind):
    """The noise by frequency, or the low sidebands of every node at the one frequency asked; empty where there is none."""
    for name, columns, rows in plots:
        if kind == "noise" and "onoise_spectrum" in columns:
            column = columns.index("onoise_spectrum")
            return [abs(row[column]) for row in rows]
        if kind == "sidebands" and any(name.endswith("_h0") for name in columns) and rows:
            return [value for name, value in sorted(zip(columns, rows[0])) if re.fullmatch(r"v\(.*\)_h-?[0-3]", name)]
    return []


def distance(kind, got, true):
    """How far off: the worst frequency's share of itself, or the furthest sideband over the largest."""
    if kind == "noise":
        return max(abs(a / b - 1) for a, b in zip(got, true, strict=True))
    return max(abs(a - b) for a, b in zip(got, true, strict=True)) / max(map(abs, true))


def one(job):
    name, (body, tone, output, source), kind, programs = job
    hertz = hertz_of(tone)
    head = f"settled\n{body}"
    if kind == "noise":
        sweep = f"dec 1 {hertz * 1e-4:g} {hertz:g}"
        asked, truth = f".pnoise v({output}) {source} {sweep} {tone}\n.end\n", f".hb {tone} 256\n.hbnoise v({output}) {source} {sweep}\n.end\n"
    else:
        sweep = f"lin 1 {hertz * 0.013:g} {hertz * 0.013:g}"
        asked, truth = f".pac {tone} {sweep}\n.end\n", f".hb {tone} 256\n.hbac {sweep}\n.end\n"
    true = answer(run(programs[1], head + truth)[0], kind)
    now, said, cost, data = run(programs[0], head + asked, True)
    before, _, cost_before, data_before = run(programs[2], head + asked, True)
    got, had = answer(now, kind), answer(before, kind)
    told = TOLD.search(said)
    unknown = "nothing says how far" in said
    taken = re.search(r"solved with (\d+) harmonics", said)
    return {
        "name": name, "kind": kind, "true": bool(true), "complete": len(got) == len(true) and bool(got),
        "off": distance(kind, got, true) if true and len(got) == len(true) else None,
        "was": distance(kind, had, true) if true and len(had) == len(true) else None,
        "told": float(told[1]) if told else 0, "unknown": unknown, "taken": int(taken[1]) if taken else 32,
        "cost": cost / cost_before if cost_before and had else None, "same": data == data_before, "said": " ".join(said.split())[-150:],
    }


def main():
    programs, parts = sys.argv[1:4], sys.argv[4:]
    circuits = {name: circuit for name, circuit in {**CIRCUITS, **SECOND}.items() if not parts or any(part in name for part in parts)}
    jobs = [(name, circuit, kind, programs) for kind in ("noise", "sidebands") for name, circuit in circuits.items()]
    rows = []
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        for row in pool.map(one, jobs):
            if not row["true"]:
                print(f"{row['name']:32} {row['kind']:9} no period with 256 harmonics")
                continue
            rows.append(row)
            off, was = (f"{row[key]:.1e}" if row[key] is not None else "none" for key in ("off", "was"))
            cost = f"{row['cost']:.2f}" if row["cost"] else "-"
            print(f"{row['name']:32} {row['kind']:9} {row['taken']:3} harmonics: off by {off}, told {row['told']:.1e}; before {was}; cost {cost}{'' if row['same'] else ', other bytes'}", flush=True)
    good = True
    for kind, bound in (("noise", 1e-2), ("sidebands", 2e-3)):
        mine = [row for row in rows if row["kind"] == kind]
        bad = [row["name"] for row in mine if row["off"] is None or (row["off"] > bound and not row["unknown"] and not 0.25 <= row["told"] / row["off"] <= 4)]
        good = good and not bad
        print(f"{kind}: {len(mine) - len(bad)} of {len(mine)} within {bound:g} or told; {sum(row['was'] is None or row['was'] > bound for row in mine)} were not before.", *bad)
    costs = [row["cost"] for row in rows if row["cost"]]
    moved = [f"{row['name']} ({row['kind']})" for row in rows if row["taken"] == 32 and not row["same"]]
    print(f"cost: median {statistics.median(costs):.2f}, most {max(costs):.2f} of {len(costs)}; other bytes at 32 harmonics: {len(moved)}", *moved)
    good = good and statistics.median(costs) <= 4 and not moved
    print("the line is", "held" if good else "MISSED")
    return 0 if good else 1


if __name__ == "__main__":
    sys.exit(main())
