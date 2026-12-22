#!/usr/bin/env python3
"""Is what tight tolerances leave between the window's steps and the loop's rounding? The line, before its first run.

    python3 rounding.py <window-added>      from a machine with the testbed's cases ($TESTBED_DATA)

`leftover.py`'s line failed on `logic_100_rc` at widths 8 and 16: 1.1e-6 however tight Newton is (it held on `logic_100_t50`,
7.6e-6 down to 2.6e-9). The largest is the step that ends on a breakpoint: it takes what is left, so a difference in
where the steps before it arrived, 1e-6 ps, is all in it, and the restart's doubling copies it on.

**The line.** The control is the loop against itself, factored in another elimination order: the same method, other
rounding. With Newton's tolerances 100 times tighter, on both cases and at widths 4, 8 and 16, the window's longest step
off is at most 3 times the control's. If it is more, something other than rounding is in it. Exit 0 or 1.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import leftover  # noqa: E402

np, WITHIN = leftover.np, 3


def main():
    leftover.RUNS = ("1u", "1nu", "4", "8", "16")
    program, broken = os.path.abspath(sys.argv[1]), []
    print("| Case | Tolerances | Loop in another order: steps; rejected; longest step off | W = 4 | W = 8 | W = 16 |")
    print("|---|---|---|---|---|---|")
    for case in leftover.CASES:
        for factor in (1, 100):
            rows = leftover.solved(program, case, factor)
            loop = rows["1u"]
            off = {run: float((np.abs(mine[3] - loop[3]) / loop[3]).max()) if len(mine[3]) == len(loop[3]) else np.inf for run, mine in rows.items()}
            print(f"| `{case}` | 1/{factor} |" + "".join(f" {rows[run][0]}; {rows[run][1]}; {off[run]:.1e} |" for run in leftover.RUNS[1:]), flush=True)
            if factor == 100:
                broken += [f"{case} at {run}" for run in leftover.RUNS[2:] if not off[run] <= WITHIN * off["1nu"]]
    print("the rest is rounding: " + ("holds" if not broken else "FAILS on " + ", ".join(broken)))
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
