#!/usr/bin/env python3
"""The held solve's settings inside candidate A's program (a-wires), judged as the combined batch judges its rows.

    python3 held_rows.py [--budget | --budget2 | --wires] [--unseen | --unseen2] <combined.py's arguments>

Rows: `was` (every solve to the same share, a factor for every length), `near` (a new length leans on the nearest factor),
`loose3`, `loose2`, `loose1` (near, and a solve that cannot be the step's last stops at 1e-3, 1e-2, 1e-1 of Newton's test).
With --budget: `was` is the program as it stands, `ground` keeps no budget there, `wires` shares
the whole diagonal of a node among its devices, `low..` is `ground` with a node's tolerance read at so many volts at least (REPORT.md, "Why 733,000 evaluations").
All with the held factor whatever the clock says, so that counts repeat. At the end: steps, rejections and iterations against `was`.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path[:0] = [os.path.join(HERE, "..", "combined"), os.path.join(HERE, "..", "evaluations")]
import combined  # noqa: E402

HELD = {"factor": "held", "near": 1, "loose": 0}
combined.ROWS |= {"was": (("a-wires",), HELD), "near": (("a-wires",), {**HELD, "near": 2.1}),
                  **{f"loose{k}": (("a-wires",), {**HELD, "near": 2.1, "loose": f"1e-{k}"}) for k in (3, 2, 1)}}
SHOWN = "was,near,loose3,loose2,loose1"
if "--budget" in sys.argv:
    sys.argv.remove("--budget")
    HELD = {"factor": "held"}
    combined.ROWS |= {"was": (("a-wires",), {**HELD, "whole": 0}), "ground": (("a-wires",), {**HELD, "whole": 1}),
                      "wires": (("a-wires",), {**HELD, "whole": 2}), **{f"low{v}": (("a-wires",), {**HELD, "whole": 1, "low": v}) for v in ("0.05", "0.1", "0.2", "0.4", "1")}}
    SHOWN = "was,ground,low0.05,low0.1,low0.2,low0.4"
if "--budget2" in sys.argv:
    sys.argv.remove("--budget2")
    HELD = {"factor": "held"}
    combined.ROWS |= {"was": (("a-wires",), {**HELD, "whole": 0, "low": 0}), "ground0.05": (("a-wires",), {**HELD, "whole": 1, "low": 0.05}),
                      **{f"low{v}": (("a-wires",), {**HELD, "whole": 0, "low": v}) for v in ("0.02", "0.05", "0.1")}}
    SHOWN = "was,low0.02,low0.05,ground0.05,low0.1"
if "--wires" in sys.argv:
    sys.argv.remove("--wires")
    combined.ROWS |= {"was": (("a-wires",), {"ladders": 0, "whole_matrix": 0}), "ladders": (("a-wires",), {"ladders": "auto", "whole_matrix": 0}),
                      "both": (("a-wires",), {"ladders": "auto", "whole_matrix": 1}), "both4": (("a-wires",), {"ladders": "auto", "whole_matrix": 1, "threads": 4})}
    SHOWN = "was,ladders,both,both4"
if "--tree" in sys.argv:
    sys.argv.remove("--tree")
    combined.ROWS |= {"was": (("a-timed",), {"factor": "held", "whole_matrix": 0}), "whole": (("a-timed",), {"factor": "held", "whole_matrix": 1}),
                      "was-auto": (("a-timed",), {"whole_matrix": 0}), "whole-auto": (("a-timed",), {"whole_matrix": 1})}
    SHOWN = "was,whole,was-auto,whole-auto"
if "--unseen2" in sys.argv:
    sys.argv.remove("--unseen2")
    import unseen2
    sys.argv += ["--cases", ",".join(unseen2.UNSEEN)]
if "--unseen" in sys.argv:
    sys.argv.remove("--unseen")
    import own
    sys.argv += ["--cases", ",".join(own.UNSEEN)]
if "--rows" not in sys.argv:
    sys.argv += ["--rows", SHOWN]
kept = {}
one = combined.one


def noted(case, row, *rest):
    r = one(case, row, *rest)
    kept[case, row] = r["counts"] if "counts" in r else None
    return r


combined.one = noted
combined.main()
print("\nagainst `was`: worst change of steps, rejections; of iterations (%); all directions, factors")
for row in dict.fromkeys(r for _, r in kept):
    if row in ("was", "ngspice"):
        continue
    moved, off, where, sums = [], 0.0, "", [0] * 6
    for case in dict.fromkeys(c for c, _ in kept):
        a, b = kept[case, "was"], kept.get((case, row))
        if not a or not b:
            moved.append(case + " refused")
            continue
        if (a["steps"], a["rejected"]) != (b["steps"], b["rejected"]):
            moved.append(f"{case} {a['steps']}/{a['rejected']} to {b['steps']}/{b['rejected']}")
        change = 100 * (b["iterations"] / a["iterations"] - 1)
        if abs(change) > abs(off):
            off, where = change, case
        sums = [s + v for s, v in zip(sums, (a["solves"], b["solves"], a["factors"], b["factors"], a["evaluations"], b["evaluations"]))]
    print(f"  {row:8s} steps moved: {', '.join(moved) or 'none'}; iterations {off:+.2f}% on {where or '-'}; directions {sums[0]} to {sums[1]}, factors {sums[2]} to {sums[3]}, evaluations {sums[4]} to {sums[5]}")
