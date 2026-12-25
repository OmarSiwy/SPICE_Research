#!/usr/bin/env python3
"""Sizes exactly on the edges of a process kit's bins, in the engine and in ngspice: two bins hold such a size, and which of
them is taken moves the current by up to a third (SkyWater's pfet_01v8_hvt at a length of 0.18 um). ngspice is asked in its
HSPICE mode, whose rule is `min <= size < max`; without it the card that stands later in the file has the size.

Usage: python3 -I edges.py <circuit-spice with BSIM4> <ngspice> <kit: .../sky130A or .../gf180mcuD> [<part of a device's name>...]
Every `.model name.N` of the kit's typical corner gives its four limits; its corners that a second bin holds too are the sizes, one
transistor a size with its drain at 1.8 V and its gate at 1.2. Per device one line: the sizes, how many of the currents are
further than `NEAR` from ngspice's, and the worst. Ends with 1 where one is.
The kit's files are data and are only read.
"""
import concurrent.futures
import os
import pathlib
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from corpus import plots_of  # noqa: E402

# gf180's NMOS are up to 2.8e-3 apart near their threshold at any size (kits-gf180mcuD.tsv), and its bins meet within 2e-3:
# there this finds a bin that is missing, on SkyWater one that is another.
NEAR = 3e-3
LIMITS = ("lmin", "lmax", "wmin", "wmax")


def bins(files):
    """Per device the limits of its bins, in the order of the cards."""
    found = {}
    for path in files:
        for card in re.split(r"(?im)^(?=\.model\s)", path.read_text(errors="replace")):
            head = re.match(r"(?i)\.model\s+(\S+)\.\d+\s+([np])mos\b", card)
            values = [re.search(rf"(?i)\b{name}\s*=\s*([-+.\de]+)", card) for name in LIMITS] if head else [None]
            if all(values):
                rows = found.setdefault((head[1].removesuffix("__model"), head[2].lower()), [])
                rows.append([float(value[1]) for value in values])
    return found


def ask(program, mine, name, kind, sizes, head, unit, folder):
    """The drain current at each size, by the engine or by ngspice."""
    sign = 1 if kind == "n" else -1
    lines = [f"* {name}", *head, ".option reltol=1e-6 abstol=1e-15 vntol=1e-9", f"vg g 0 {1.2 * sign}"]
    for row, (length, width) in enumerate(sizes):
        lines.append(f"vd{row} d{row} 0 {1.8 * sign}\nx{row} d{row} g 0 0 {name} l={length * unit:.9g} w={width * unit:.9g}")
    deck, raw = os.path.join(folder, "deck.sp"), os.path.join(folder, "raw")
    with open(deck, "w") as out:
        out.write("\n".join(lines) + "\n.save " + " ".join(f"i(vd{row})" for row in range(len(sizes))) + "\n.op\n.end\n")
    command = [*program, deck, f"out={raw}", "format=raw", "threads=1"] if mine else [*program, "-b", "-r", raw, deck]
    done = subprocess.run(command, capture_output=True, text=True, errors="replace", timeout=300, cwd=folder)
    if not os.path.exists(raw):
        raise SystemExit(f"{name}: no answer: {(done.stderr or done.stdout)[-300:]}")
    plot = plots_of(open(raw, "rb").read())[0]
    return [plot[2].at(0, plot[1].index(f"i(vd{row})")).real for row in range(len(sizes))]


def main():
    spice, ngspice, kit, *parts = sys.argv[1:]
    kit = pathlib.Path(kit)
    if (kit / "libs.tech/combined").exists():
        files = sorted((kit / "libs.ref/sky130_fd_pr/spice").glob("*__tt.pm3.spice"))
        head, unit = [f".lib {kit}/libs.tech/ngspice/sky130.lib.spice tt", ".option wnflag=1"], 1e6
    else:
        library = kit / "libs.tech/ngspice"
        files = [library / "sm141064.ngspice"]
        head, unit = [f".include {library}/design.ngspice", f".lib {library}/sm141064.ngspice typical", ".option wnflag=1"], 1

    def judge(entry):
        (name, kind), rows = entry
        held = lambda size: sum(a <= size[0] <= b and c <= size[1] <= d for a, b, c, d in rows)
        long, wide = max(row[1] for row in rows), max(row[3] for row in rows)
        # The widest and the longest size of all are in no bin of ngspice's by a rounding: the middle of the last bin there.
        ends = lambda low, high, top: (low, high if high < top else (low + high) / 2)
        sizes = sorted(size for size in {(length, width) for a, b, c, d in rows for length in ends(a, b, long) for width in ends(c, d, wide)} if held(size) > 1)
        with tempfile.TemporaryDirectory() as one, tempfile.TemporaryDirectory() as two:
            mine = ask([spice], True, name, kind, sizes, head, unit, one)
            told = ask([ngspice, "-D", "ngbehavior=hsa"], False, name, kind, sizes, head, unit, two)
        off = [(abs(a - b) / max(abs(b), 1e-15), size) for a, b, size in zip(mine, told, sizes)]
        return name, len(sizes), sum(far > NEAR for far, _ in off), max(off)

    wanted = [entry for entry in bins(files).items() if len(entry[1]) > 1 and all(part in entry[0][0] for part in parts)]
    if not wanted:
        raise SystemExit("no model of this kit has bins")
    apart = 0
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for name, count, wrong, (far, (length, width)) in pool.map(judge, wanted):
            apart += wrong
            print(f"{name}: {count} sizes, {wrong} apart; the worst {far:.2e} at l={length:g} w={width:g}", flush=True)
    print(f"{apart} apart")
    sys.exit(apart > 0)


if __name__ == "__main__":
    main()
