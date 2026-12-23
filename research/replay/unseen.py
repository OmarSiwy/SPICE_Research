#!/usr/bin/env python3
"""Replay's steps and added error on circuits and tolerances it was not judged on in the core (README.md, "Chosen by itself").

    python3 unseen.py <window-added> <decks> [tight=<f>] <case>...

`tight` divides reltol, abstol and vntol. A case is a description in <decks>, one of the sizes below, or the testbed's own. The limit is
ngspice's distance from the same grid solved to convergence, as the core's loop has it with ngspice's point, and at least a microvolt:
stricter than `counts.py`, which also allows 1% of ngspice's total error. Exit 1 where a step moves or an error is over it.
"""
import os
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
for folder in ("window", "vs-ngspice"):
    sys.path.insert(0, os.path.join(HERE, "..", folder))
import added  # noqa: E402
import compare as c  # noqa: E402

LARGER = {
    "logic_30k": lambda: c.with_analysis(c.logic(24, 375), ("tran", 10e-12, 0.36e-9)),
    "tran_chain_100k": lambda: c.with_analysis(c.chain(50000, True), ("tran", 10e-12, 0.6e-9)),
    "ring_30k": lambda: c.with_analysis(c.rings(558), ("tran", 10e-12, 0.5e-9)),
}


def deck(decks, case):
    path = os.path.join(decks, case + ".txt")
    if case in LARGER and not os.path.exists(path):
        open(path, "w").write(LARGER[case]().core_text())
    if not os.path.exists(path):
        return added.deck(case)
    kept = [line for line in open(path) if not line.startswith("watch")]
    out = os.path.join(decks, case + ".all")
    open(out, "w").writelines(kept)
    return out


def main():
    program, decks, rest = os.path.abspath(sys.argv[1]), sys.argv[2], sys.argv[3:]
    tight = [word for word in rest if word.startswith("tight=")]
    broken = []
    print(f"{' '.join(tight) or 'default tolerances'}\n\n| Case | Transistors | Steps; rejected | Evaluations, loop; replay | ngspice's distance, worst; rms uV | Replay's | Share of the limit | s |\n|---|---|---|---|---|---|---|---|")
    for case in [word for word in rest if "=" not in word]:
        began = time.time()
        path = deck(decks, case)
        size = sum(line.startswith("m ") for line in open(path))
        done = subprocess.run([program, path, *tight, "1", "1u", "1r"], capture_output=True, text=True)
        if done.returncode:
            print(f"| `{case}` | {size} | FAILED: {done.stderr.strip().splitlines()[:1]} |", flush=True)
            broken.append(case + " failed")
            continue
        ngspice, loop, replay = (dict(zip(f[::2], f[1::2])) for f in (line.split() for line in done.stdout.splitlines()))
        if int(replay["evaluations"]) == 0:
            broken.append(case + " never moved: no evidence")
        # Were it both sides that replay, or neither, a run would be compared with itself.
        if replay["evaluations"] == loop["evaluations"]:
            broken.append(case + " compared with itself")
        moved = any(replay[key] != loop[key] for key in ("accepted", "rejected"))
        share = max(float(replay[key]) / max(float(ngspice[key]), 1e-6) for key in ("worst", "rms"))
        if moved or share > 1:
            broken.append(case + (" moved" if moved else "") + (" over" if share > 1 else ""))
        volts = lambda row: f"{float(row['worst']) * 1e6:.3g}; {float(row['rms']) * 1e6:.3g}"
        print(f"| `{case}` | {size} | {loop['accepted']}; {loop['rejected']}{' MOVED ' + replay['accepted'] + '; ' + replay['rejected'] if moved else ''} | {int(loop['evaluations']):,}; {int(replay['evaluations']):,} | {volts(ngspice)} | {volts(replay)} | {share:.2g} | {time.time() - began:.0f} |", flush=True)
    print("part 1: " + ("holds" if not broken else "FAILS on " + ", ".join(broken)))
    return 1 if broken else 0


if __name__ == "__main__":
    sys.exit(main())
