#!/usr/bin/env python3
"""The added error of the core's window of time steps, against a line written before the first run.

    python3 added.py <window-added> [<case>...]       from a machine with the testbed's cases ($TESTBED_DATA)

**The line (committed before any of these numbers existed).** On every case of the testbed's fast set, `gain` and `attack`
included, at widths 4, 8 and 16: the added error of the published voltages, worst and root mean square, is at most the
larger of ngspice's own distance on its grid and 1% of ngspice's total error (`cases.json`, at its points). One case over
it at one width fails the window. Steps accepted and rejected must be width 1's, or the case is judged as having moved
the grid and is reported as a failure too.

Added error: the distance from the same grid solved to convergence, in the core (`added.zig`). ngspice's own distance is
the core's at width 1, which takes ngspice's grid and publishes ngspice's point. Exit 0 when the line holds, 1 when not.
"""
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "testbed"))
DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
CASES = ["tran_chain_100", "tran_post_200", "ring_100", "logic_100", "sram_100", "sampler_100", "logic_100_t50", "sampler_100_t50",
         "logic_100_rc", "mesh_100", "tran_post_200_shuffled", "logic_1k", "pulse_train",
         "opamp_loop", "opamp_open", "chain_analog", "sleeper", "latch", "crossing", "snap", "crowd"]
WIDTHS = (1, 4, 8, 16)
SHARE = 0.01


def deck(case):
    """The case as the core reads it: the testbed's own text, no node watched, since every one is judged."""
    import tempfile
    lines = [line for line in open(os.path.join(DATA, "cases", case + ".txt")) if not line.startswith("watch")]
    path = os.path.join(tempfile.mkdtemp(), case + ".txt")
    open(path, "w").writelines(lines)
    return path


def main():
    program, names = os.path.abspath(sys.argv[1]), sys.argv[2:] or CASES
    record = json.load(open(os.path.join(HERE, "..", "testbed", "cases.json")))
    over = []
    print("| Case | Steps; rejected | ngspice's distance, worst; rms uV | 1% of its error, uV | " + " | ".join(f"W = {w}: worst; rms uV; share" for w in WIDTHS[1:]) + " |")
    print("|---|---|---|---|" + "---|" * (len(WIDTHS) - 1))
    for case in names:
        done = subprocess.run([program, deck(case), *map(str, WIDTHS)], capture_output=True, text=True)
        if done.returncode:
            print(f"| `{case}` | FAILED: {done.stderr.strip().splitlines()[0] if done.stderr.strip() else done.returncode} |", flush=True)
            over.append(case)
            continue
        rows = [dict(zip(fields[::2], fields[1::2])) for fields in (line.split() for line in done.stdout.splitlines())]
        own = [float(rows[0]["worst"]), float(rows[0]["rms"])]
        total = [SHARE * value * 1e-3 for value in record[case]["fine"]["ngspice_mV"]["at its points"]]
        text = f"| `{case}` | {rows[0]['accepted']}; {rows[0]['rejected']} | {own[0] * 1e6:.3g}; {own[1] * 1e6:.3g} | {total[0] * 1e6:.3g}; {total[1] * 1e6:.3g} |"
        for row in rows[1:]:
            share = max(float(row[key]) / max(mine, one) for key, mine, one in zip(("worst", "rms"), own, total))
            moved = (row["accepted"], row["rejected"]) != (rows[0]["accepted"], rows[0]["rejected"])
            text += f" {float(row['worst']) * 1e6:.3g}; {float(row['rms']) * 1e6:.3g}; {share:.2g}{' OVER' if share > 1 else ''}{' MOVED ' + row['accepted'] + ';' + row['rejected'] if moved else ''} |"
            if share > 1 or moved:
                over.append(f"{case} at {row['width']}")
        print(text, flush=True)
    print(f"the line {'holds on every case' if not over else 'FAILS: ' + ', '.join(over)}")
    return 1 if over else 0


if __name__ == "__main__":
    sys.exit(main())
