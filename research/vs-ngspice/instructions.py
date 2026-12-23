#!/usr/bin/env python3
"""The instructions of a whole run on one worker, of two builds of the core:
counts, so any machine will do.

Usage (from this directory; `runner.sh instructions` prepares a runner of GitHub's):
    python3 -I instructions.py <old vs-driver> <new vs-driver> [name=value ...] <case>...

Counted by valgrind (callgrind without a cache), which knows no AVX-512: both
builds are for x86_64_v3. The reading of the description and the writing of
the answers are in the count, the same in both.
"""
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)  # `-I` leaves the script's own folder out
sys.dont_write_bytecode = True
import fastest  # noqa: E402


def count(driver, path, work, pins):
    answers = os.path.join(work, "answers")
    words = ["valgrind", "--tool=callgrind", "--callgrind-out-file=/dev/null", driver, path, answers, "workers=1", "repeats=1", *pins]
    done = subprocess.run(words, capture_output=True, text=True, cwd=work, check=False)
    found = re.search(r"Collected : ([0-9]+)", done.stderr)
    if done.returncode or not found:
        raise SystemExit(done.stderr[-2000:])
    rows = [line for line in open(answers) if line.startswith("row ")]
    return int(found[1]), rows


def main():
    names = [a for a in sys.argv[3:] if "=" not in a]
    pins = [a for a in sys.argv[3:] if "=" in a]
    if not names:
        sys.stderr.write(__doc__)
        return 2
    print(f"one worker; pins: {' '.join(pins) or 'none'}\n| Case | Old, millions | New | New over old | Bytes |\n|---|---|---|---|---|")
    for name in names:
        circuit = fastest.Layout(name) if name in fastest.LAYOUTS else fastest.Circuit(name)
        with tempfile.TemporaryDirectory() as work:
            path = os.path.join(work, "case.txt")
            open(path, "w").write(circuit.core)
            (old, before), (new, after) = (count(driver, path, work, pins) for driver in sys.argv[1:3])
        print(f"| `{name}` | {old / 1e6:,.1f} | {new / 1e6:,.1f} | {new / old:.5f} | {'equal' if before == after else 'DIFFER'} |", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
