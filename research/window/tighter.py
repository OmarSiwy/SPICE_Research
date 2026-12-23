#!/usr/bin/env python3
"""The window's steps against the loop's with every step iterated once more than ngspice asks. The line, before its run.

    python3 tighter.py <window-added>      from a machine with the testbed's cases ($TESTBED_DATA)

`rounding.py`'s line failed: the loop in another elimination order moves by 1e-10, the window's steps by up to 1.1e-6 on
`logic_100_rc`. That number is the same at 10 and at 100 times tighter tolerances, and fell to 1.4e-7 at the one width
whose iterations changed. So the guess is a step whose last update passed both: its leftover stays what it was, and only a
tolerance that asks for one more iteration removes it.

**The line.** At tolerances 10,000 and 100,000 times tighter, on both cases and at widths 4, 8 and 16, counts are the loop's and
the longest step off is at most 1e-8, a hundredth of `method.py`'s. If one is over it, the window has a fault that is
neither rounding nor Newton's leftover, and it is to be found before the window is called the loop's method. Exit 0 or 1.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, HERE)
import leftover  # noqa: E402

np, OFF_MAX, JUDGED = leftover.np, 1e-8, (10_000, 100_000)


def main():
    leftover.RUNS = ("1u", "1nu", "4", "8", "16")
    program, broken = os.path.abspath(sys.argv[1]), []
    print("| Case | Tolerances | Loop: iterations | Loop in another order: longest step off | " + " | ".join(f"W = {run}: steps; rejected; iterations; longest step off" for run in leftover.RUNS[2:]) + " |")
    print("|---|---|---|---|---|---|---|")
    for case in leftover.CASES:
        for factor in (1, 100, 1_000, *JUDGED):
            rows = leftover.solved(program, case, factor)
            loop, text = rows["1u"], ""
            for run in leftover.RUNS[1:]:
                mine = rows[run]
                off = float((np.abs(mine[3] - loop[3]) / loop[3]).max()) if len(mine[3]) == len(loop[3]) else np.inf
                text += f" {off:.1e} |" if run == "1nu" else f" {mine[0]}; {mine[1]}; {mine[2]}; {off:.1e} |"
                if factor in JUDGED and run != "1nu" and (mine[:2] != loop[:2] or off > OFF_MAX):
                    broken.append(f"{case} at {run}, 1/{factor}")
            print(f"| `{case}` | 1/{factor} | {loop[2]} |{text}", flush=True)
    print("with Newton's leftover gone the window is the loop: " + ("holds" if not broken else "FAILS on " + ", ".join(broken)))
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
