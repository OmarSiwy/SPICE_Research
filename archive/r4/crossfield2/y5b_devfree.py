#!/usr/bin/env python3
"""y5b_devfree.py -- lead 5 on real structure: a factor that never changes.
P = G_lin + (2/h) C   (wires, supply mesh and every capacitance; NO device conductance) is symmetric and does not depend on
the device state, so one factor per step size serves every Newton iteration, time step, lane and device corner.
Measured on the round-3 sky130 matrices (real R, C, coupling and connectivity; synthetic device conductances, 15% of gates
mid-transition): spectral radius of I - P^-1 A (chord / IMEX passes contract only if it is below 1), the error left after
two passes, and GMRES(A, P^-1) iterations.  Counts only.  Run: python3 -I y5b_devfree.py
"""
import sys, os, time, pickle
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla
from lib import A_of, surrogate, nd_perm, fgmres, its_to
FND = dict(RAM128=8.75e8, housekeeping=7.21e9)      # round 3: refactor count of A under nested dissection (sum of r_k^2)
for name, hs in (('RAM128', (10e-12, 2.5e-12, 1e-12)), ('housekeeping', (10e-12, 1e-12))):
    M = pickle.load(open(f'/home/claude/work/r3/netlists/cache_{name}.pkl', 'rb')); perm = None; rng = np.random.default_rng(5)
    gd = M['Gdev']; print(f'[{name}] n={gd.shape[0]}  device stamps: {gd.nnz} entries, largest |g| {np.abs(gd.data).max():.1e} S')
    for h in hs:
        t0 = time.time(); a = 2 / h; A = A_of(M, a); P = sp.csc_matrix(A - gd); n = A.shape[0]
        if perm is None: perm = nd_perm(surrogate(P))
        lu = sla.splu(sp.csc_matrix(P[perm][:, perm]), permc_spec='NATURAL', diag_pivot_thresh=0.0, options=dict(SymmetricMode=True)); S = lu.L.nnz + lu.U.nnz - n
        def Pinv(v):
            y = np.empty(n); y[perm] = lu.solve(v[perm]); return y
        asym = abs(P - P.T).max()
        v = rng.standard_normal(n); v /= np.linalg.norm(v); e0 = v.copy(); nr = []
        for k in range(40):
            w = v - Pinv(A @ v); nr.append(np.linalg.norm(w)); v = w / nr[-1]
            if k == 1: two = nr[0] * nr[1]
        rho = float(np.exp(np.mean(np.log(nr[-10:]))))
        b = rng.standard_normal(n); x, g, res, hist = fgmres(lambda z: A @ z, b, Pinv, rtol=1e-10, m=60)
        g6 = its_to(hist, 1e-6); g10 = g if hist[-1] < 1e-10 else None
        gg = g10 or 60; own = gg * (S + A.nnz) + gg * gg * n; full = FND[name] + S
        print(f'   h = {h*1e12:5.1f} ps: nnz(L+U) of P {S}, |P - P^T| {asym:.1e}; spectral radius of I - P^-1 A ~ {rho:.3f}; error after 2 passes x{two:.2e} (random start); '
              f'GMRES its to 1e-6 / 1e-10: {g6} / {g10}; per Newton iteration {gg} x (solve + product) + orthogonalisation = {own:.2e} pairs against refactor + solve {full:.2e} -> {full/own:.1f}x   [{time.time()-t0:.1f} s]')
