#!/usr/bin/env python3
"""The hot-path gate behind `zig build hotpath`: the hot-path program and the
list of today's known fails in; every check that fails and is not listed, and
every listed one that passes, out. Exit 1 when there is either.

Usage: gate.py <program> <known fails> [report]

The checks, one name each (`kind/what`):

- `runs/<circuit>/<analysis>`: the analysis completes, in a process of its
  own, so a crash is a fail like another.
- `workers/<circuit>/<analysis>`: one worker and two give the same bytes.
- `allocations/<circuit>/<analysis>`: twice the steps, points or frequencies
  take at most `EXTRA_ALLOCATIONS` more allocator calls (a list that doubles
  takes one).
- `faults/<circuit>/<analysis>`: the second run in one process faults at
  most `FAULTS_MAX` pages: memory was not handed back between batches.
- `width/<symbol>`: some innermost loop of the symbol with at least
  `LOOP_ARITHMETIC` floating-point instructions works on whole vectors of
  this host, and the symbol exists. It sees that such a loop exists, not
  that it runs.

The list holds one name a line, then `#` and why it fails or what removes it.
It may only shrink: an entry that passes must go, and a name that the list on
branch `main` does not hold cannot be added. `report` prints every check.
"""
import os
import subprocess
import sys

import loops

EXTRA_ALLOCATIONS = 2
FAULTS_MAX = 64
LOOP_ARITHMETIC = 4
SECONDS_MAX = 120
# An analysis whose length `scale` moves; the others go through one unit.
SCALED = {"tran", "dc", "ac", "sp", "noise", "sens_ac", "pss", "pac", "pnoise"}
# The per-entry and per-lane bodies the audits named.
WIDE = {
    "tile replay": r"front\.tileRectangle",
    "supernode update": r"front\.subtract",
    "matrix apply": r"linear\.apply\.apply",
    "limited lanes": r"limitedLanes",
    "step bounds": r"policy\.bound",
    "step history": r"past\.Past\.accept",
    "Newton acceptance": r"newton\.accept",
    "dense solve": r"dense_lu\.solveDense",
    "dense eigenvalues": r"dense_eigen\.",
    "noise output": r"^noise\.(run|sweep)",
    "spectral transform": r"spectral\.forward",
    "shooting carry": r"flow\.Flow.*\.(carry|period|advance)",
}


def run(program, circuit, analysis, *knobs):
    """The lines of one process as dictionaries, or why there are none."""
    try:
        done = subprocess.run([program, circuit, analysis, *knobs], capture_output=True, text=True, timeout=SECONDS_MAX)
    except subprocess.TimeoutExpired:
        return [], f"over {SECONDS_MAX} s"
    if done.returncode != 0:
        return [], f"exit {done.returncode}: {done.stderr.strip().splitlines()[0] if done.stderr.strip() else 'no message'}"
    return [dict(field.split("=", 1) for field in line.split()) for line in done.stdout.splitlines()], ""


def pair_checks(program, circuit, analysis):
    """The checks of one circuit and analysis: name, whether it passes, what was seen."""
    pair = f"{circuit}/{analysis}"
    one, why = run(program, circuit, analysis, "repeats=2")
    if not one or one[0]["status"] != "complete":
        yield f"runs/{pair}", False, why or " ".join(f"{k}={v}" for k, v in one[0].items() if k in ("status", "refused"))
        return
    yield f"runs/{pair}", True, "complete"
    yield f"faults/{pair}", int(one[1]["faults"]) <= FAULTS_MAX, f"{one[1]['faults']} page faults in the second run (at most {FAULTS_MAX})"
    two, why = run(program, circuit, analysis, "workers=2")
    yield f"workers/{pair}", bool(two) and two[0]["hash"] == one[0]["hash"], why or "the bytes of 1 and 2 workers differ"
    if analysis in SCALED:
        long, why = run(program, circuit, analysis, "scale=2")
        if not long or long[0]["status"] != "complete":
            yield f"allocations/{pair}", False, why or "twice the length did not complete"
            return
        calls = [int(line["allocations"]) for line in (one[0], long[0])]
        units = [line["units"] for line in (one[0], long[0])]
        yield (f"allocations/{pair}", calls[1] - calls[0] <= EXTRA_ALLOCATIONS,
               f"{calls[0]} allocations at {units[0]} units, {calls[1]} at {units[1]}")


def width_checks(program):
    """The checks of the named symbols, against this host's vector width."""
    with open("/proc/cpuinfo", encoding="ascii", errors="replace") as handle:
        widest = 8 if "avx512f" in handle.read() else 4
    for label, pattern in WIDE.items():
        found = list(loops.symbols(program, pattern))
        best = 0
        for _, address, size in found:
            instructions = loops.disassemble(program, address, size)
            for span in loops.innermost(instructions):
                counted = loops.census(instructions, span)
                if sum(counted.values()) >= LOOP_ARITHMETIC:
                    best = max(best, *counted)
        name = f"width/{label.replace(' ', '_')}"
        yield name, best >= widest, f"widest loop {best} lanes of {widest}" if found else f"no symbol matches {pattern}"


def listed(text):
    """The names of a list of known fails."""
    names = [line.split("#")[0].strip() for line in text.splitlines()]
    return [name for name in names if name]


def known_on_main(path):
    """The list as branch `main` holds it, or None where there is no such branch or file."""
    folder, name = os.path.split(os.path.abspath(path))
    done = subprocess.run(["git", "-C", folder, "show", f"main:./{name}"], capture_output=True, text=True)
    return set(listed(done.stdout)) if done.returncode == 0 else None


def main():
    if len(sys.argv) not in (3, 4):
        sys.stderr.write(__doc__)
        return 2
    program, path = os.path.abspath(sys.argv[1]), sys.argv[2]
    with open(path, encoding="utf-8") as handle:
        known = listed(handle.read())
    if len(known) != len(set(known)):
        sys.exit(f"{path} names a check twice")
    pairs = [line.split() for line in subprocess.run([program, "list"], capture_output=True, text=True, check=True).stdout.splitlines()]
    checks = [check for pair in pairs for check in pair_checks(program, *pair)]
    checks += width_checks(program)
    if len(sys.argv) == 4:
        for name, passes, seen in checks:
            print("pass" if passes else "FAIL", name, "#", seen)
    fails = {name: seen for name, passes, seen in checks if not passes}
    wrong = [f"FAIL {name}: {seen}" for name, seen in fails.items() if name not in known]
    wrong += [f"FIXED {name}: take it out of {path}" for name in known if name not in fails]
    before = known_on_main(path)
    if before is not None:
        wrong += [f"ADDED {name}: the list may only shrink" for name in known if name not in before]
    for line in wrong:
        print(line)
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
