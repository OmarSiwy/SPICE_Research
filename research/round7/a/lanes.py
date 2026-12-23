#!/usr/bin/env python3
"""Eight time steps side by side in a vector, on one core: counts of the window against candidate A's, and their price (LINES.md, C).

    python3 lanes.py <case> ...           in research/testbed, on a runner

A's parts in ms are measured (campaign/matrix/logs/rest-pieces.txt, our Intel, medians); a circuit without a row of its own
is priced with logic_10k's parts scaled by transistors, unknowns and iterations, and is only an illustration.
"""
import concurrent.futures
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [os.path.join(HERE, "..", "..", "testbed"), os.path.join(HERE, "..", "..", "campaign", "combined")]
import combined  # noqa: E402
import testbed  # noqa: E402

PARTS = {"digital_pll_use": dict(solve=1250, evaluate=727, assemble=503, bound=124, test=103, publish=78),
         "digital_pll": dict(solve=248, evaluate=207, assemble=95, bound=21, test=22, publish=15),
         "logic_10k": dict(solve=92, evaluate=92, assemble=55, bound=16, test=14, publish=9)}
SIDE, SWEEP = 1 / 3, 9.5 / 33.5         # a lane's visit of eight side by side over a single one; a right side of eight over one alone
ROWS = ["A-thin"] + [f"at-once-W{w}-budget{held}" for w in (8, 16) for held in ("", "-held")]


def one(case, row):
    ideas, options = combined.ROWS[row]
    return testbed.run("tran", case, ideas, None, added=1, **options)


for case in sys.argv[1:]:
    with concurrent.futures.ThreadPoolExecutor(os.cpu_count()) as pool:
        done = dict(zip(ROWS, pool.map(lambda r: one(case, r), ROWS)))
    a = done["A-thin"]["counts"]
    scale = lambda k: a["iterations"] * done["A-thin"]["size"]["unknowns" if k == "solve" else "devices"] / (275 * (5222 if k == "solve" else 10444))
    parts = PARTS.get(case) or {k: v * scale(k) for k, v in PARTS["logic_10k"].items()}
    print(f"{case}: A's parts {'measured' if case in PARTS else 'scaled'}, {sum(parts.values()):.0f} ms")
    for row, r in done.items():
        c, n = r["counts"], r["notes"]
        width = int(row.split("-W")[1].split("-")[0]) if row != "A-thin" else 1
        applied = n.get("applications", 0)
        if width == 1:
            ms = dict(parts)
        else:
            lanes, eights = c["iterations"] / a["iterations"], width / 8
            ms = {"evaluate": parts["evaluate"] * c["evaluations"] / a["evaluations"], "assemble": parts["assemble"] * lanes * SIDE, "test": parts["test"] * lanes * SIDE,
                  "bound": parts["bound"] * c["iterations"] / a["steps"] * SIDE, "publish": parts["publish"] * c["iterations"] / a["steps"] * SIDE,
                  "solve": parts["solve"] / a["solves"] * applied * eights * 8 * SWEEP}
        total = sum(ms.values())
        print(f"  {row:24s} steps {c['steps']:5d} rej {c['rejected']:3d} rounds {c['rounds']:5d} lanes {c['iterations']:6d} evaluations {c['evaluations']:9d} solves {c['solves']:6d} applied {applied:6.0f} | "
              f"added {r.get('added', {}).get('worst', -1):.1e} {r.get('added', {}).get('rms', -1):.1e} | ms " + " ".join(f"{k} {v:.0f}" for k, v in ms.items()) + f" | {total:.0f}, {total / sum(parts.values()):.2f} of A", flush=True)
