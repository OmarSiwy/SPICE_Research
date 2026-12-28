#!/usr/bin/env python3
"""Trial E, counted: python3 -I krylov_shooting.py <circuit-spice built with dump.patch> [part of a name]
The period map `M` of each deck of shoot.py at 256 steps, as the engine carries it, and its mismatch: the Krylov steps on `(I - M) x = mismatch` to 1e-3 and 1e-6 of it,
a line a period of shooting, and how many modes of `M` are over a hundredth."""
import os
import re
import subprocess
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import decks  # noqa: E402

NAMES = {"BSIM4 switch on 20f, 8", "BSIM4 switch on 1p, 8", "clocked pair, 8", "ring mixer, 8", "switched capacitor, 8", "rectifier, slow output, 8", "Gilbert cell, 8", "amplifier 10, 0.1 V",
         "amplifier 1000, 0.1 V", "amplifier 1000, 0.5 V", "Gilbert cells, 50", "inverters, 6, at 1 GHz", "inverters, 40, at 1 GHz", "buck", "amplifier of 20, 40 wires each", "corpus ring_oscillator, 15"}


def steps(matrix, right, share):
    """GMRES by modified Gram-Schmidt twice: how many steps until the residual is under `share` of the right side."""
    norm = np.linalg.norm(right)
    if norm == 0:
        return 0
    basis, rows = [right / norm], np.zeros((len(right) + 1, len(right)))
    for j in range(len(right)):
        w = matrix @ basis[j]
        for _ in range(2):
            for i, v in enumerate(basis):
                part = v @ w
                rows[i, j] += part
                w = w - part * v
        rows[j + 1, j] = np.linalg.norm(w)
        e = np.zeros(j + 2)
        e[0] = norm
        y = np.linalg.lstsq(rows[:j + 2, :j + 1], e, rcond=None)[0]
        if np.linalg.norm(rows[:j + 2, :j + 1] @ y - e) <= share * norm or rows[j + 1, j] < 1e-14 * norm:
            return j + 1
        basis.append(w / rows[j + 1, j])
    return len(right)


def main():
    print(f"{'deck':34}{'n':>5}  steps to 1e-3 (1e-6), a period of shooting; modes over 0.01")
    for name, kind, deck, tone, _ in decks.every():
        if name not in NAMES or len(sys.argv) > 2 and sys.argv[2] not in name:
            continue
        with tempfile.TemporaryDirectory() as folder:
            open(f"{folder}/d.cir", "w").write(f"trial\n{deck}.pss {tone} 256\n.end\n")
            with open(f"{folder}/told", "w") as told:
                subprocess.run([sys.argv[1], f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], stdout=subprocess.DEVNULL, stderr=told, env={**os.environ, "BAL_MAP": "1"})
            said, n = [], 0
            with open(f"{folder}/told") as told:
                for line in told:
                    if not (found := re.match(r"MAP n=(\d+)", line)):
                        continue
                    n = int(found[1])
                    table = np.array([np.fromstring(next(told), sep=" ") for _ in range(n)])
                    mismatch, period_map = table[:, 0], table[:, 1:]
                    matrix = np.eye(n) - period_map
                    said.append(f"{steps(matrix, mismatch, 1e-3)} ({steps(matrix, mismatch, 1e-6)}) of {int(np.sum(np.abs(np.linalg.eigvals(period_map)) > 1e-2))}")
        print(f"{name:34}{n:5}  {'; '.join(said)}", flush=True)


if __name__ == "__main__":
    main()
