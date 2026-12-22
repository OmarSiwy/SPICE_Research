#!/usr/bin/env python3
"""The `linear` scope's cheap gates, on a built hotpath-linear:
gate.py <binary> <descriptions directory>. Exit 1 when one fails.

1. Allocations per unit of work: each analysis run at N and 2N steps,
   points or frequencies; the extra allocator calls over the extra units
   must stay at or under the row's bound.
2. Packed loops: in each named symbol, some innermost loop of eight or more
   floating-point instructions must use vectors at least as wide as the row
   says (which loop runs most is not in the file, so this catches a loop
   that fell back to scalar, not one that is seldom reached).
3. Bytes: one worker and two give the same answer hash."""
import os, re, subprocess, sys
import loops

binary, cases = sys.argv[1:3]
failed = 0

def run(case, *knobs):
    text = subprocess.run([binary, "case", os.path.join(cases, case + ".txt"), *knobs], capture_output=True, text=True).stderr
    rows = {line.split("\t")[0]: line.split("\t") for line in text.splitlines()}
    if "run" not in rows or "alloc" not in rows:
        sys.exit(f"no run of {case} {knobs}: {text[:300]}")
    fields = dict(zip(rows["run"][3::2], rows["run"][4::2]))
    return int(rows["alloc"][2]), int(fields["steps"]) or int(fields["points"]), rows["answer"][1]

def say(good, text):
    global failed
    failed += not good
    print("ok  " if good else "FAIL", text)

SWEEP = ["start=1e6", "stop=1e11", "source=1"]
for name, case, short, long, bound in [
    ("tran, per step", "tran_post_200", ["tran", "step=10e-12", "stop=1e-9"], ["tran", "step=10e-12", "stop=2e-9"], 0),
    ("dc, per point", "dc_sweep_64", ["dc", "source=1", "start=0", "stop=1.2", "step=0.02"], ["dc", "source=1", "start=0", "stop=1.2", "step=0.01"], 0),
    ("ac, per frequency", "ac_amp_100", ["ac", "points=26", *SWEEP], ["ac", "points=52", *SWEEP], 0),
    ("noise, per frequency", "ac_amp_100", ["noise", "output=101", "points=26", *SWEEP], ["noise", "output=101", "points=52", *SWEEP], 0),
    ("sp, per frequency", "ac_amp_100", ["sp", "source2=0", "points=26", *SWEEP], ["sp", "source2=0", "points=52", *SWEEP], 0),
]:
    (calls, units, _), (more, longer, _) = run(case, *short), run(case, *long)
    rate = (more - calls) / (longer - units)
    say(rate <= bound, f"allocations {name}: {rate:.3f} ({calls} at {units}, {more} at {longer}; bound {bound})")

WIDTH = {"s": 1, 128: 2, 256: 4, 512: 8}
for pattern, least in [
    (r"front\.tileRectangle", 8),
    (r"dense_lu\.solveDense$", 8),
    (r"dense_eigen\.finite$", 4),
    (r"^noise\.run", 4),
    (r"^pss\.run", 4),
]:
    symbols = list(loops.functions(binary, pattern))
    if not symbols:
        say(False, f"packed {pattern}: no such symbol")
    for symbol, address, size in symbols:
        instructions = loops.disassemble(binary, address, size)
        widths = [max(WIDTH[kind] for kind, count in found[0].items() if count) for span in loops.loops(instructions) if sum((found := loops.census(instructions, *span))[0].values()) >= 8]
        say(max(widths, default=0) >= least, f"packed {symbol[:70]}: widest loop {max(widths, default=0)} lanes (least {least})")

for case, knobs in [("ac_amp_100", ["ac", "points=60", *SWEEP]), ("ac_amp_100", ["noise", "output=101", "points=60", *SWEEP]), ("pulse_20", ["pss", "steady=harmonic_balance"])]:
    one, two = run(case, *knobs, "workers=1")[2], run(case, *knobs, "workers=2")[2]
    say(one == two, f"bytes of {case} {knobs[0]} at 1 and 2 workers")
sys.exit(1 if failed else 0)
