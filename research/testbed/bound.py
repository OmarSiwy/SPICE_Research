#!/usr/bin/env python3
"""The most an idea on one term could save, from the logged counts of the baseline.

    python3 bound.py <term> [case ...] [--full] [--with <id>,<id>]

Terms with a price (price.py): evaluation, test, assembly, factor, solve, carry, step, barrier: the time without that
term at all. Two terms are counts: `iterations`, a step that needs one linear system (and two, the least ngspice's test
allows); `steps`, no step held by truncation or by the rule that a step may only double: the longest step and the
breakpoints alone. `--with` starts from other ideas, since what is left to save depends on what is taken.
"""
import sys

sys.dont_write_bytecode = True
import cases  # noqa: E402
import price  # noqa: E402
import testbed  # noqa: E402


def main():
    arguments = [a for a in sys.argv[1:] if not a.startswith("--")]
    ideas = ()
    if "--with" in sys.argv:
        listed = sys.argv[sys.argv.index("--with") + 1]
        ideas = tuple(listed.split(","))
        arguments.remove(listed)
    if not arguments:
        raise SystemExit(__doc__)
    term, names = arguments[0], arguments[1:]
    chosen = names or [c for g in cases.TRANSIENT for c in cases.GROUPS[g][1 if "--full" in sys.argv else 0]]
    testbed.build()
    full = price.Prices()
    without = None if term in ("iterations", "steps") else price.Prices(without=(term,))
    print(f"{'case':18s} most `{term}` could save: time on 1, 4, 16, 32, 64 cores, with a card")
    for case in chosen:
        bench = "op" if case.startswith("op_") else "dc" if case.startswith("dc_") else "tran"
        result = testbed.run(bench, case, ideas, full, keep_rounds=True)
        counts, times = result["counts"], result["modelled"]
        if without:
            least = price.modelled(without, result["rounds"], result["size"], counts["steps"] + counts["rejected"])
            print(f"{case:18s} " + " ".join(f"{times[k] * 1e3 / least[k] if least[k] else float('inf'):7.2f}" for k in times))
        elif term == "iterations":
            attempts = max(1, counts["steps"] + counts["rejected"])
            print(f"{case:18s} {counts['iterations']} systems, {counts['iterations'] / attempts:.2f} a step: at most {counts['iterations'] / attempts:.2f}x, {counts['iterations'] / attempts / 2:.2f}x under ngspice's test")
        else:
            held = counts["by_error"] + counts["by_growth"]
            print(f"{case:18s} {counts['steps']} steps: {counts['capped']} at the longest step, {counts['at_breakpoint']} at breakpoints, {counts['by_error']} by truncation, "
                  f"{counts['by_growth']} doubling: at most {counts['steps'] / max(1, counts['steps'] - held):.2f}x")
    return 0


if __name__ == "__main__":
    sys.exit(main())
