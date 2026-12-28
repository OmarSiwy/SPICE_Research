#!/usr/bin/env python3
"""How far the instructions of one and the same run lie apart: python3 repeat.py <out.jsonl>. Eight runs of each, whole and cut off after the first steps."""
import json
import multiprocessing
import sys
import tempfile

import front


def one(job):
    name, whole = job
    core = front.deck_of(name)
    step, end, longest = front.longest_of(core)
    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
        for part in (1,) if whole else (1e-9, 1e-6, 1e-4):
            out = front.go(name, core, step, end * part, longest if whole else end * part, {}, work)
            if not isinstance(out, str):
                break
    return {"circuit": name, "whole": whole, "instructions": out[0], "counts": out[1]}


if __name__ == "__main__":
    names = [n for n in front.KIND if front.KIND[n] != "refusing" and n not in ("crystal_oscillator", "load_switch", "charge_pump", "lc_vco", "colpitts")]
    with multiprocessing.Pool(front.JOBS) as pool, open(sys.argv[1], "w") as file:
        rows = pool.map(one, [(n, w) for n in names for w in (True, False) for _ in range(8)], 1)
        file.write("".join(json.dumps(r) + "\n" for r in rows))
    print("most over least of eight equal runs: the whole, the set-up, and the loop between them at its worst; the counts of steps and iterations are the same" if all(len({tuple(r["counts"]) for r in rows if r["circuit"] == n and r["whole"] == w}) == 1 for n in names for w in (True, False)) else "COUNTS DIFFER")
    spread = {}
    for n in names:
        a, b = (sorted(r["instructions"] for r in rows if r["circuit"] == n and r["whole"] == w) for w in (True, False))
        spread[n] = (a[-1] / a[0], b[-1] / b[0], (a[-1] - b[0]) / (a[0] - b[-1]))
    for n in sorted(names, key=lambda n: -spread[n][2]):
        print(f"{n:20}" + "".join(f"{v:9.3f}" for v in spread[n]))
