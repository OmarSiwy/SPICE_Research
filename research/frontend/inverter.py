#!/usr/bin/env python3
"""An inverter of SkyWater's own transistors, switched: its output in the engine and in ngspice, at rest and in time.

Usage: python3 -I inverter.py <circuit-spice with bsim4va> <ngspice> <kit, e.g. ~/.ciel/sky130A> [stages]
Both run at their own accuracy and at a careful one, and every run is held against ngspice's careful one: the root of
the mean square of the difference over the run, over the supply, and the two delays at half the supply. The card says
version 4.5, whose equations ngspice has apart and the engine has not (docs/DECISIONS.md NL10): `4.8` is ngspice's
careful run of the same circuit with the cards marked so, which shows how much of a difference that is.
"""
import math
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from kits import at_times, curve, plots_of  # noqa: E402

SUPPLY, STOP = 1.8, 4e-9
CAREFUL = ".option reltol=1e-6 abstol=1e-15 vntol=1e-9 chgtol=1e-18\n"


def deck(library, stages, careful):
    chain = "".join(f"xn{k} n{k + 1} n{k} 0 0 sky130_fd_pr__nfet_01v8 w=1 l=0.15\nxp{k} n{k + 1} n{k} vdd vdd sky130_fd_pr__pfet_01v8 w=2 l=0.15\nc{k} n{k + 1} 0 2f\n" for k in range(stages))
    return (f"inverters\n{CAREFUL if careful else ''}.lib {library} tt\n{chain}vdd vdd 0 {SUPPLY}\n"
            f"vin n0 0 pulse(0 {SUPPLY} 0.5n 50p 50p 1n 2n)\n.tran {'1p' if careful else '10p'} 4n{' 0 1p' if careful else ''}\n.save v(n0) v(n{stages}) i(vdd)\n")


def run(program, text, folder):
    is_ngspice = "ngspice" in pathlib.Path(program).name
    (folder / "deck.sp").write_text(text + ".end\n")
    command = [program, "-b", "-r", "out.raw", "deck.sp"] if is_ngspice else [program, "deck.sp", "out=out.raw", "format=raw", "threads=1"]
    (folder / "out.raw").unlink(missing_ok=True)
    began = time.monotonic()
    told = subprocess.run(command, capture_output=True, text=True, cwd=folder)
    if not (folder / "out.raw").exists():
        raise SystemExit(told.stderr[-600:])
    return plots_of((folder / "out.raw").read_bytes())[-1], time.monotonic() - began


def crossings(plot, name):
    """When the curve passes half the supply, on the line between its points."""
    times, volts = [t.real for t in curve(plot, "time")], [v.real for v in curve(plot, name)]
    return [t + (u - t) * (SUPPLY / 2 - a) / (b - a) for t, u, a, b in zip(times, times[1:], volts, volts[1:]) if (a - SUPPLY / 2) * (b - SUPPLY / 2) < 0]


def main():
    spice, ngspice = (os.path.abspath(p) for p in sys.argv[1:3])
    kit, stages = pathlib.Path(sys.argv[3]).expanduser().resolve(), int(sys.argv[4]) if len(sys.argv) > 4 else 1
    library, out = kit / "libs.tech/combined/sky130.lib.spice", f"v(n{stages})"
    with tempfile.TemporaryDirectory() as made:
        folder = pathlib.Path(made)
        marked = folder / "kit/libs.tech"
        shutil.copytree(kit / "libs.tech/combined", marked / "combined")
        shutil.copytree(kit / "libs.ref/sky130_fd_pr/spice", folder / "kit/libs.ref/sky130_fd_pr/spice")
        for path in marked.parent.rglob("*.spice"):
            path.chmod(0o644)
            path.write_text(re.sub(r"version(\s*=\s*)4\.50*\b", r"version\g<1>4.8.2", path.read_text(errors="replace")))
        runs = {
            "ngspice, careful": run(ngspice, deck(library, stages, True), folder),
            "ngspice, careful, 4.8": run(ngspice, deck(marked / "combined/sky130.lib.spice", stages, True), folder),
            "engine, careful": run(spice, deck(library, stages, True), folder),
            "ngspice": run(ngspice, deck(library, stages, False), folder),
            "engine": run(spice, deck(library, stages, False), folder),
        }
    grid = [STOP * k / 4000 for k in range(1, 4001)]
    print(f"{stages} stage{'s' if stages > 1 else ''}; rms of {out} over {SUPPLY} V, delays in ps, from ngspice's careful run")
    for against in ("ngspice, careful", "ngspice, careful, 4.8"):
        right = at_times(runs[against][0], out, grid)
        enter, leave = crossings(runs[against][0], "v(n0)"), crossings(runs[against][0], out)
        print(f"\nagainst {against}: delays {1e12 * (leave[0] - enter[0]):.3f} and {1e12 * (leave[1] - enter[1]):.3f}")
        for name, (plot, took) in runs.items():
            values = at_times(plot, out, grid)
            rms = math.sqrt(sum(abs(a - b) ** 2 for a, b in zip(values, right)) / len(grid)) / SUPPLY
            own = crossings(plot, out)
            shift = [1e12 * (a - b) for a, b in zip(own, leave)]
            print(f"  {name:22} rms {rms:.1e}  crossings off by {' '.join(f'{s:+.3f}' for s in shift)}  points {len(plot[2])}  {took:.2f} s")


if __name__ == "__main__":
    main()
