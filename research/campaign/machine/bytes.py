#!/usr/bin/env python3
"""Bytes a visit reads, lines it fetches, and where a whole window lives, for blocks of 1 and 2 unknowns.

A visit solves one block at every step of a window from linear models kept from before. Counted from the fields each row
needs, not measured. An inverter has 1 unknown, 2 transistors of its own and 4 whose gates it drives; a NAND2 has 2
unknowns, 4 of its own and 4 gates. `lines used` is the share of the fetched bytes that is read (mem-lines' question)."""
LINE = 64
# Fields of a model against its source, as in block_loop.cpp; a drain row and a gate row read these.
POINT, OWN, GATE = 3, 8, 4                    # d g b; f, g x3, q, c x3; q, c x3
ALL = 22                                      # 3 + f 2 + g 5 + q 3 + c 9
BLOCKS = {"inverter": (1, 2, 4, 3), "NAND2": (2, 4, 4, 4)}   # unknowns, own, gates held, outside nodes read

def lines_of(offsets, size=8):
    return len({o * size // LINE for o in offsets})

def record352(row):                           # at[4]; f[4] g[16] q[4] c[16], full rows
    used = list(range(4)) + [4 + row] + [8 + 4 * row + k for k in range(4)] + [24 + row] + [28 + 4 * row + k for k in range(4)]
    return len(used) * 8, lines_of(used) * LINE   # the record starts a line in ci-relax-timed (alignas 64: 384 bytes)

def forms(kind, steps):
    n, own, held, outside = BLOCKS[kind]
    per = steps
    waves = (n + outside) * 8
    a, b = record352(0), record352(1)
    out = {}
    out["record of 352 (384 with padding)"] = (own * a[0] + held * b[0], own * a[1] + held * b[1], 384)
    out["ci-relax-timed: with the replay test"] = (own * a[0] + held * b[0] + (own + held) * 48, own * a[1] + held * b[1] + (own + held) * 64, 384)
    drain, gate = (POINT + OWN) * 8, (POINT + GATE) * 8
    out["record of 192"] = (own * drain + held * gate, (own * 3 + held * 3) * LINE, 192)
    single = lambda doubles, slopes: doubles * 8 + slopes * 4
    out["record of 128, slopes single"] = (own * single(POINT + 2, 6) + held * single(POINT + 1, 3), (own + held) * 2 * LINE, 128)
    out["tile of 8 steps"] = (own * drain + held * gate, own * drain + held * gate, 176)
    out["tile of 8 steps, slopes single"] = (own * single(POINT + 2, 6) + held * single(POINT + 1, 3),) * 2 + (120,)
    # NOT TO BE BUILT: owner's rule O-BA, a replay reads each device's own cells. Only the least a visit could read.
    # The block's rows: a constant, and for every column (own and outside) a conductance or a capacitance or both.
    row = {"inverter": 8, "NAND2": 2 * 2 + 2 * 4 + 2 * 2 + 3 * 2}[kind] * 8
    out["a bound only: one kept sum (rule O-BA)"] = (row, row, None)
    return waves, out, row

def level(megabytes):                         # one Zen 4 or Sapphire Rapids core: L1 32-48 kB, L2 1-2 MB, 2-4 MB of L3 a core
    return "L1" if megabytes < .04 else "L2" if megabytes < 1.5 else "L3" if megabytes < 32 else "memory"

for kind in BLOCKS:
    for steps in (8, 32):
        waves, out, row = forms(kind, steps)
        n, own, held, outside = BLOCKS[kind]
        print(f"\n{kind}, {steps} steps: a visit also reads {waves} bytes of waveforms a step")
        print(f"  {'form':40s} read/step fetched/step used  a visit kB   window of 10k, 100k transistors, MB (one core's share of 16)")
        for name, (read, fetched, model) in out.items():
            total = [(t * steps * model if model else t / own * steps * row) / 1e6 for t in (1e4, 1e5)]
            where = ", ".join(f"{m:.0f} ({m / 16:.1f}: {level(m / 16)})" for m in total)
            print(f"  {name:40s} {read:9d} {fetched:12d} {read / fetched:5.0%} {fetched * steps / 1e3:10.1f}   {where}")
