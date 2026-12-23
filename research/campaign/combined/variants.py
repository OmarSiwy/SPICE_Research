#!/usr/bin/env python3
"""a-timed's settings side by side on one thread, interleaved: medians of the parts of the loop, in ms.

    python3 variants.py <case>[,<case>] <settings> [/ <settings>] ...       settings: name=value ..., or program=<file> first

REPEATS (7) runs of each with profile=1.
"""
import importlib.util
import os
import statistics
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("threads_", os.path.join(HERE, "threads.py"))
threads = importlib.util.module_from_spec(spec)
spec.loader.exec_module(threads)
PARTS = ("test", "evaluate", "assemble", "held", "held_factor", "publish", "bound", "loop")
INSIDE = ("start", "sweeps", "products", "orthogonal", "tests")


def main():
    sides = [s.split() for s in " ".join(sys.argv[2:]).split(" / ")]
    print(next(line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name")))
    for case in sys.argv[1].split(","):
        rows = {i: [] for i in range(len(sides))}
        for _ in range(int(os.environ.get("REPEATS", "7"))):
            for i, side in enumerate(sides):
                program = side[0][8:] if side[0].startswith("program=") else threads.turns.PROGRAM
                rows[i].append(threads.run(program, case, 1, "profile=1", *[s for s in side if not s.startswith("program=")])["notes"])
        print(f"{case}\n  {'':44s}" + "".join(f"{p:>12s}" for p in PARTS) + " | solve:" + "".join(f"{p:>12s}" for p in INSIDE))
        for i, side in enumerate(sides):
            of = lambda f: statistics.median(f(n) for n in rows[i])
            print(f"  {' '.join(side)[-44:]:44s}" + "".join(f"{1e3 * of(lambda n: n[p + '_s']):12.1f}" for p in PARTS) + " |       "
                  + "".join(f"{1e3 * of(lambda n: (n['held_s'] - n['held_factor_s']) * n['in_' + p]):12.1f}" for p in INSIDE), flush=True)


if __name__ == "__main__":
    main()
