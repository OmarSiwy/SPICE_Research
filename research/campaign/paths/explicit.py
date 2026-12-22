#!/usr/bin/env python3
"""How short a step an explicit method may take, from the circuit's own matrices (cF12-LIM, lin-lim), and how
well conditioned they are (ES-H3: 1-norm, Hager's estimate, unscaled).

    python3 explicit.py <case> ...          in research/testbed; reads windows of cg-couple's `snapshot=`

The fastest time constant is 1 over the largest eigenvalue of C^-1 G on the real matrices of a window. An explicit
one-stage method is stable to 2 of them; a stabilised one of s stages (Runge-Kutta-Chebyshev) to about 0.65 s^2 of them.
Each stage is one evaluation of every device that waits for the stage before, and a solve with C.
"""
import json
import os
import subprocess
import sys
import tempfile

import numpy as np
from scipy.sparse import csr_matrix
from scipy.sparse.linalg import LinearOperator, eigs, norm, onenormest, splu

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")


def windows(case, at):
    with tempfile.NamedTemporaryFile() as f:
        done = subprocess.run([f"{DATA}/build/testbed", "tran", case, f"data={DATA}", "ideas=r5w-W,cg-couple,ce-publish", "by=block", "width=8", "strict=1", f"snapshot={f.name}", f"at={at}"], capture_output=True, text=True, check=True)
        head = np.fromfile(f, np.int32, 4)
        if not len(head):
            return                                                          # the run had fewer rounds than `at`
        n, width, entries, _ = head
        np.fromfile(f, np.float64, 1)
        start, column = np.fromfile(f, np.int32, n + 1), np.fromfile(f, np.int32, entries)
        np.fromfile(f, np.int32, entries)
        a = np.fromfile(f, np.float64, 3 * width)[:width]
        G, C = (np.fromfile(f, np.float64, entries * width).reshape(entries, width) for _ in range(2))
    for k in range(0, width, 4):
        g, c = (csr_matrix((M[:, k], column, start), shape=(n, n)) for M in (G, C))
        solve = splu(c.tocsc())
        largest = abs(eigs(LinearOperator((n, n), lambda x: solve.solve(g @ x)), k=1, which="LM", tol=1e-3, maxiter=5000, return_eigenvectors=False)[0])
        A = (g + a[k] * c).tocsc()
        inverse = splu(A)
        condition = norm(A, 1) * onenormest(LinearOperator((n, n), matvec=inverse.solve, rmatvec=lambda x: inverse.solve(x, "T"), matmat=inverse.solve, rmatmat=lambda x: inverse.solve(x, "T")))
        yield 1 / largest, a[k], json.loads(done.stdout)["counts"]["steps"], condition


for case in sys.argv[1:]:
    end = next(float(line.split()[2]) for line in open(f"{DATA}/cases/{case}.txt") if line.startswith("tran"))
    seen = [w for at in (3, 10, 20, 40, 80) for w in windows(case, at)]
    tau, steps = min(w[0] for w in seen), seen[0][2]
    euler = end / (2 * tau)
    stages = max(2, int(np.ceil(np.sqrt(end / steps / tau / .65))))
    print(f"{case:18} {end * 1e9:5.1f} ns in {steps} steps; fastest time constant {tau * 1e15:8.2f} fs (of {len(seen)} matrices); explicit Euler {euler:9.0f} steps in a row; {stages} stages a step of ngspice's mean length: {stages * steps} evaluations in a row; condition of the step's matrix at most {max(w[3] for w in seen):.1e}")
