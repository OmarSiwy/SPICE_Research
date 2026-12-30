#!/usr/bin/env python3
"""The run of a large balance with and without the check of P25: timed.sh python3 clock.py <the program before> <the program now> [count]
Amplifiers of 10,000 and 100,000 devices, equal with `fold=0` and all unlike, one thread and four, in turns beside a second copy of the program before; the least of each and
the memory at the peak. With `count` the instructions in place of the time, once each, and the folded one's too."""
import glob
import os
import random
import shutil
import subprocess
import sys
import tempfile
import time

BEFORE, NOW = sys.argv[1:3]
COUNTS = sys.argv[3:] == ["count"]
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "balance"))
sys.argv[1:] = ["-", "-"]
import decks  # noqa: E402


def unlike(devices):
    """The suite's amplifier written out, each transistor and capacitor off by its own hundredth: `sized/hb_amplifier_unlike_*` at any size."""
    dice, equal = random.Random(1), decks.sized(devices)
    head = "\n".join(line for line in equal.split("\n") if line.startswith((".model nch", "vdd", "vin", ".options", ".temp"))) + "\n"
    around = lambda value: f"{value * dice.gauss(1, 0.01):.6g}"
    text = [head]

    def block(name, inside, outside, level):
        if level == 0:
            text.append(f"rg{name} {inside} g{name} 1k\nm{name} d{name} g{name} 0 0 nch w={around(2)}u l=0.1u\nrl{name} v d{name} 5k\ncl{name} d{name} 0 {around(5)}f\nro{name} d{name} {outside} 5k\n")
            return
        text.append(f"rg{name} {inside} w{name} {1000 / 10 ** level:g}\ncg{name} w{name} 0 {around(5 * 10 ** level)}f\nro{name} z{name} {outside} {5000 / 10 ** level:g}\n")
        for k in range(10):
            block(f"{name}_{k}", f"w{name}", f"z{name}", level - 1)

    for top in (1, 2):
        block(f"_{top}", "in", "out", len(str(devices)) - 2)
    return "".join(text)


PROGRAMS = {"before": BEFORE, "now": NOW, "copy": BEFORE}
PERF = shutil.which("perf") or max(glob.glob("/nix/store/*/bin/perf"), key=os.path.getmtime)
with tempfile.TemporaryDirectory() as folder:
    for devices, turns in ((10000, 9), (100000, 4)):
        for kind, deck in [("equal, fold=0", decks.sized(devices) + ".options fold=0\n"), ("unlike", unlike(devices))] + ([("folded", decks.sized(devices))] if COUNTS else []):
            with open(f"{folder}/d.cir", "w") as file:
                file.write(f"t\n{deck}.hb 100meg 7\n.end\n")
            for threads in (1, 4):
                least, peak = dict.fromkeys(PROGRAMS, 1e99), {}
                for turn in range(1 if COUNTS else turns):
                    for name in list(PROGRAMS)[:: 1 if turn % 2 else -1]:
                        command = [PROGRAMS[name], f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", f"threads={threads}"]
                        if COUNTS:
                            subprocess.run([PERF, "stat", "-x,", "-e", "instructions:u", "-o", f"{folder}/count", *command], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                            least[name], peak[name] = int(next(line for line in open(f"{folder}/count") if "instructions" in line).split(",")[0]) / 1e9, 0
                            continue
                        began = time.perf_counter()
                        run = subprocess.Popen(command, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                        used = os.wait4(run.pid, 0)[2]
                        least[name], peak[name] = min(least[name], time.perf_counter() - began), used.ru_maxrss / 1024
                print(f"{devices} devices, {kind}, {threads} threads: before {least['before']:.3f} {'G' if COUNTS else 's'}, now {least['now']:.3f}, {least['now'] / least['before']:.3f} of it, the copy {least['copy'] / least['before']:.3f}"
                      + ("" if COUNTS else f"; {peak['before']:.0f} and {peak['now']:.0f} MB, {peak['now'] / peak['before']:.3f}"), flush=True)
