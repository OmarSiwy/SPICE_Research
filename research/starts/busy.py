#!/usr/bin/env python3
"""Both starts on the operating points of any case of `compare.py`, against
stock ngspice's: whether a start lands a latch, a ring or a memory cell on
another valid point.

Usage: python3 -I busy.py <driver built with -Dprobe> <case>...
Per case and start: status, iterations and rungs, device evaluations a
transistor, the run, and how many nodes lie outside ngspice's bound.
"""
import importlib.util
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("compare", os.path.join(HERE, "..", "vs-ngspice", "compare.py"))
compare = importlib.util.module_from_spec(spec)
spec.loader.exec_module(compare)


def main():
    compare.DRIVER["release_probe"] = sys.argv[1]
    outside = 0
    for case in sys.argv[2:]:
        d = compare.CASES[case]()
        d.analysis, d.watch = ("op",), []
        with tempfile.TemporaryDirectory() as work:
            answers = compare.ngspice_answers(d, compare.run_ngspice(compare.NGSPICE, d.ngspice_deck("x"), work, case), None)
            for start in ("continuation", "wave_order"):
                core = compare.run_core("release_probe", d.core_text(), work, case, 1, pins=(f"initialiser={start}",))
                values = dict(zip(core["columns"], core["rows"][0]))
                off = sum(abs(values[n] - v) > compare.RELTOL * abs(v) + compare.VNTOL for n, v in answers.items())
                outside += off
                print(f"{case} {start}: {core['status']}, iterations {core['iterations'][0]} [{core['continuation'][0]}], "
                      f"{core['regions']['evaluate'][1] / len(d.transistors):.1f} evaluations a transistor, "
                      f"{core['run_ns'][0] / 1e6:.1f} ms, {off} of {len(answers)} nodes outside", flush=True)
    raise SystemExit(1 if outside else 0)


if __name__ == "__main__":
    main()
