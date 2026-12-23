#!/usr/bin/env python3
"""Replay in the core against `a-timed`'s counts and the accuracy rule: parts 1 to 3 of the line in README.md.

    python3 counts.py <window-added> [<case>...]    from a machine with the testbed's cases and program ($TESTBED_DATA)

Evaluations are the transistors that the steps' iterations evaluated, the first pass at the operating point left out on both
sides. They are judged on the four cases of 10,000 transistors alone, steps and added error on every case. The loop's row is
width 1 publishing the updated point, which is what replay is judged with. Exit 0 when all three parts hold.
"""
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "window"))
import added  # noqa: E402

LARGE = ["tran_chain_10k", "logic_10k", "sram_10k", "ring_10k"]
NEAR = 0.02
PROGRAM = os.environ.get("TESTBED_PROGRAM", os.path.join(added.DATA, "build", "testbed"))


def timed_program(case):
    """The counts of `a-timed` on `case`."""
    done = subprocess.run([PROGRAM, "tran", case, "ideas=a-timed", f"data={added.DATA}"], capture_output=True, text=True)
    if done.returncode:
        raise SystemExit(f"{case}: {done.stderr.strip()[-400:]}")
    return json.loads(done.stdout)["counts"]


def main():
    program, names = os.path.abspath(sys.argv[1]), sys.argv[2:] or added.CASES + LARGE
    record = json.load(open(os.path.join(HERE, "..", "testbed", "cases.json")))
    broken = []
    print("| Case | Loop: steps; rejected; iterations; evaluations | Replay | `a-timed` | Evaluations: replay over `a-timed`; loop over replay | Added error: worst; rms uV; share of the limit |")
    print("|---|---|---|---|---|---|")
    for case in names:
        done = subprocess.run([program, added.deck(case), "1", "1u", "1r"], capture_output=True, text=True)
        if done.returncode:
            print(f"| `{case}` | FAILED: {done.stderr.strip().splitlines()[:1]} |", flush=True)
            broken.append(f"{case} failed")
            continue
        ngspice, loop, replay = (dict(zip(fields[::2], fields[1::2])) for fields in (line.split() for line in done.stdout.splitlines()))
        theirs = timed_program(case)
        steps = lambda row: (int(row["accepted"]), int(row["rejected"]))
        ratio = int(replay["evaluations"]) / theirs["evaluations"]
        if case in LARGE and abs(ratio - 1) > NEAR:
            broken.append(f"{case}: evaluations {ratio:.3f}")
        if replay["evaluations"] == loop["evaluations"]:
            broken.append(f"{case}: compared with itself")
        if steps(replay) != steps(loop) or steps(replay) != (theirs["steps"], theirs["rejected"]):
            broken.append(f"{case}: steps")
        total = [added.SHARE * value * 1e-3 for value in record[case]["fine"]["ngspice_mV"]["at its points"]]
        share = max(float(replay[key]) / max(float(ngspice[key]), one) for key, one in zip(("worst", "rms"), total))
        if share > 1:
            broken.append(f"{case}: error {share:.2g}")
        show = lambda row: f"{row['accepted']}; {row['rejected']}; {row['iterations']}; {int(row['evaluations']):,}"
        print(f"| `{case}` | {show(loop)} | {show(replay)} | {theirs['steps']}; {theirs['rejected']}; {theirs['iterations']}; {theirs['evaluations']:,} | {ratio:.3f}; {int(loop['evaluations']) / int(replay['evaluations']):.2f} | {float(replay['worst']) * 1e6:.3g}; {float(replay['rms']) * 1e6:.3g}; {share:.2g} |", flush=True)
    print("parts 1 to 3: " + ("hold" if not broken else "FAIL on " + ", ".join(broken)))
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
