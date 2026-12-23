#!/usr/bin/env python3
"""Another order of the assembly's sums against main's, under replay: steps, iterations and added error (parts 4 and 5 of
the line in README.md).

    judge.py <old window-added> <new window-added> <decks> [tight=<f>] <case>...

`tight` divides reltol, abstol and vntol. A case is a description in <decks> or the testbed's own. Steps and rejections must be equal,
iterations within 1%, and the new program's added error, worst and root mean square, at most the campaign's limit: the larger of
ngspice's own distance from the same grid solved to convergence and 1% of ngspice's total error (`cases.json`, where the case has one),
and never under a microvolt, about what a published digit is worth. The two programs' errors are compared in all their digits: a
case in which none differs was not judged, since another order of sums that ran must show there. Exit 1 where one fails.
"""
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "window"))
import added  # noqa: E402

NEAR = 0.01


def deck(decks, case):
    path = os.path.join(decks, case + ".txt")
    if not os.path.exists(path):
        return added.deck(case)
    out = os.path.join(decks, case + ".all")
    with open(out, "w") as text:
        text.writelines(line for line in open(path) if not line.startswith("watch"))
    return out


def rows(program, path, tight):
    """ngspice's point, and replay."""
    done = subprocess.run([program, path, *tight, "1", "1r"], capture_output=True, text=True)
    if done.returncode:
        raise RuntimeError(str(done.stderr.strip().splitlines()[:1]))
    return [dict(zip(f[::2], f[1::2])) for f in (line.split() for line in done.stdout.splitlines())]


def main():
    old, new, decks, rest = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2]), sys.argv[3], sys.argv[4:]
    tight = [word for word in rest if word.startswith("tight=")]
    record = json.load(open(os.path.join(HERE, "..", "testbed", "cases.json")))
    broken = []
    print(f"{' '.join(tight) or 'default tolerances'}\n\n| Case | Steps; rejected; iterations; evaluations, main | Blocks | Limit, worst; rms uV | Added, main | Blocks | Share | The two errors apart, uV |\n|---|---|---|---|---|---|---|---|")
    for case in [word for word in rest if "=" not in word]:
        try:
            path = deck(decks, case)
            (ngspice, before), (_, after) = rows(old, path, tight), rows(new, path, tight)
        except (RuntimeError, OSError) as why:
            print(f"| `{case}` | FAILED: {why} |", flush=True)
            broken.append(case + " failed")
            continue
        total = [0.0, 0.0]
        if not tight and case in record and "fine" in record[case]:
            total = [added.SHARE * value * 1e-3 for value in record[case]["fine"]["ngspice_mV"]["at its points"]]
        limit = [max(float(ngspice[key]), one, 1e-6) for key, one in zip(("worst", "rms"), total)]
        share = max(float(after[key]) / most for key, most in zip(("worst", "rms"), limit))
        apart = abs(int(after["iterations"]) / int(before["iterations"]) - 1)
        if any(before[key] != after[key] for key in ("accepted", "rejected")):
            broken.append(case + " steps")
        if apart > NEAR:
            broken.append(f"{case} iterations {apart:.3f}")
        if all(before[key] == after[key] for key in ("worst", "rms", "time")):
            broken.append(case + " the same digits: not judged")
        if share > 1:
            broken.append(case + " error")
        counts = lambda row: f"{row['accepted']}; {row['rejected']}; {row['iterations']}; {int(row['evaluations']):,}"
        volts = lambda pair: f"{pair[0] * 1e6:.3g}; {pair[1] * 1e6:.3g}"
        error = lambda row: volts([float(row[key]) for key in ("worst", "rms")])
        print(f"| `{case}` | {counts(before)} | {counts(after)} | {volts(limit)} | {error(before)} | {error(after)} | {share:.2g} | {abs(float(after['worst']) - float(before['worst'])) * 1e6:.1g} |", flush=True)
    print("parts 4 and 5: " + ("hold" if not broken else "FAIL on " + ", ".join(broken)))
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
