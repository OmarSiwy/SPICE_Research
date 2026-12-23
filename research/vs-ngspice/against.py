#!/usr/bin/env python3
"""One build of the core against another on the cases of `compare.py`: for
each case and setting whether both took the same steps and iterations, and
the largest difference of their answers. Counts and answers only, no time.

Usage: python3 -I against.py <old vs-driver> <new vs-driver> [set=<name>,...] [<case>...]
    sets: plain    every case as compare.py runs it
          method   transients with method=gear2
          start    transients from start=rest (every unknown given, zero)
          window   transients with window=4, 8 and 16
          noise    AC cases asked for their noise at their first watched node
    Without cases, every one whose name does not end in 10k.
A transient's difference is in volts at each point and node, and its grid's in
seconds; another analysis' is relative to the largest value of the column.
Exit 1 when a pair takes other counts or finishes differently.
"""
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)  # `-I` leaves the script's own folder out
sys.dont_write_bytecode = True
import compare  # noqa: E402

SETS = {
    "plain": (None, [()]),
    "method": ("tran", [("method=gear2",)]),
    "start": ("tran", [("start=rest",), ("start=rest", "method=gear2")]),
    "window": ("tran", [("window=4",), ("window=8",), ("window=16",)]),
    "noise": ("ac", None),
}


def difference(old, new, transient):
    """The largest difference of two tables' values, and of their first column."""
    if len(old) != len(new) or any(len(a) != len(b) for a, b in zip(old, new)):
        return None
    if not old:
        return 0.0, 0.0
    scale = [1.0 if transient else max(abs(row[k]) for row in old) or 1.0 for k in range(len(old[0]))]
    worst = [0.0, 0.0]
    for a, b in zip(old, new):
        for k, (x, y) in enumerate(zip(a, b)):
            if x != x and y != y:
                continue  # both say "not asked"
            far = abs(x - y) / scale[k]
            worst[k == 0] = max(worst[k == 0], far if far == far else float("inf"))
    return worst[0], worst[1]


def main():
    arguments = sys.argv[1:]
    if len(arguments) < 2:
        sys.stderr.write(__doc__)
        return 2
    compare.DRIVER = {"old": arguments[0], "new": arguments[1]}
    sets, names = list(SETS), []
    for argument in arguments[2:]:
        if argument.startswith("set="):
            sets = argument[4:].split(",")
        else:
            names.append(argument)
    names = names or [name for name in compare.CASES if not name.endswith("10k")]
    failed, largest = 0, {}
    for name in names:
        description = compare.CASES[name]()
        kind = description.analysis[0]
        with tempfile.TemporaryDirectory() as work:
            if kind == "tran":
                compare.watch_swinging(description, work, name)
            text = description.core_text()
            for chosen in sets:
                wanted, settings = SETS[chosen]
                if wanted not in (None, kind):
                    continue
                for pins in settings or [(f"noise={description.watch[0]}",)]:
                    label = f"{name} {' '.join(pins)}".strip()
                    runs = [compare.run_core(build, text, work, label.replace(" ", "."), 1, pins=pins) for build in ("old", "new")]
                    keys = ("status", "iterations", "steps")
                    counts = [tuple(run.get(key) for key in keys) for run in runs]
                    far = difference(runs[0]["rows"], runs[1]["rows"], kind == "tran")
                    same = counts[0] == counts[1] and far is not None
                    failed += not same
                    if far is not None:
                        key = (chosen, kind)
                        largest[key] = max(largest.get(key, 0.0), far[0])
                    steps = runs[1].get("steps") or {}
                    print(f"{label:40} {'same counts' if same else 'OTHER COUNTS'} {runs[1]['status']}"
                          f" accepted {steps.get('accepted')} rejected {steps.get('rejected')} iterations {steps.get('iterations')}"
                          f" difference {'none: other tables' if far is None else f'{far[0]:.2e}, grid {far[1]:.2e}'}", flush=True)
                    if not same:
                        print(f"    old {counts[0]}\n    new {counts[1]}", flush=True)
    for (chosen, kind), far in largest.items():
        print(f"largest, {chosen} {kind}: {far:.3e}")
    print(f"{failed} pairs with other counts")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
