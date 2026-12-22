#!/usr/bin/env python3
"""D-ST4: iterations from a guessed rail, by when the guess is given up, against the start from zero (op/KILL.md)."""
import json, os, subprocess
OP = os.path.join(os.environ["TESTBED_DATA"], "build", "op")
def run(circuit, *options): return json.loads(subprocess.run([OP, circuit, *options], capture_output=True, text=True).stdout)
for clamp in ([], ["rule=clamp", "bound=1"]):
    total = dict.fromkeys(("zero", "never", "after 10", "third move"), 0)
    print("clamp of 1 V" if clamp else "no clamp", "| circuit, guess: from zero | never given up, after 10, third move (rail)")
    for circuit in ("regulated-2", "regulated-10", "regulated-20", "follower-2", "follower-10", "follower-36"):
        zero = run(circuit, *clamp)
        for guess in (0, .6, 1.2, 1.8):
            r = [run(circuit, f"torn={guess}", f"giveup={g}", *clamp) for g in (0, 10, 3)]
            for k, v in zip(total, [zero, *r]): total[k] += v["iterations"]
            print(f"  {circuit:13s} {guess:3.1f}: {zero['iterations']:4d} | " + "  ".join(f"{v['iterations']:4d} {v['how']:6s} ({v['rail']:.4f})" for v in r))
    print("  sum", total)
