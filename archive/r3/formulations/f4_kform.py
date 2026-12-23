"""F4: B1 on a mesh with package inductance, in two formulations of the mesh block.
Nodal-companion (K-form): each R+L branch is the conductance 1/(R + alpha L) -> the mesh block stays SPD.
MNA: one current unknown per inductive branch -> the mesh block is symmetric indefinite (quasi-definite).
Measures: inertia and condition of the mesh block, outer FGMRES iterations of B1 (exact mesh factor), and how many
iterations a mesh factor built at another step size costs (is 'once per topology' still true?).
Run: python3 -I f4_kform.py
"""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla
from f1_forms import rails_elems, assemble, GND
from common import fgmres
t0 = time.time(); nx = 40; per = 7; nc = nx * nx

def system(alpha, pkgL, form='NA'):
    n, E = rails_elems(nx, nx, alpha=alpha, pkgL=pkgL)
    rail = np.zeros(n + 64, bool); rail[[c * per + k for c in range(nc) for k in (0, 1)]] = True
    sup = {e[1] for e in E if e[0] == 'V'}
    inmesh = lambda a: a == GND or rail[a] or a in sup
    Em = [e for e in E if e[0] == 'V' or (e[0] in ('G', 'L') and inmesh(e[1]) and inmesh(e[2]))]
    A = assemble(n, E, form); P = assemble(n, Em, form)
    keep = np.array([i for i in range(n) if i not in sup]) if form == 'NA' else np.arange(A.shape[0])
    isG = rail[keep] if form == 'NA' else np.concatenate([rail[:n] | np.isin(np.arange(n), list(sup)), np.ones(A.shape[0] - n, bool)])
    return sp.csr_matrix(A), sp.csr_matrix(P), isG

def b1_its(A, Pfac, isG, rtol=1e-10):
    n = A.shape[0]; iG = np.where(isG)[0]; iL = np.where(~isG)[0]
    luL = sla.splu(sp.csc_matrix(A[iL][:, iL]), permc_spec='MMD_AT_PLUS_A', diag_pivot_thresh=0.0)
    luG = sla.splu(sp.csc_matrix(Pfac[iG][:, iG]), permc_spec='COLAMD'); AGL = A[iG][:, iL]
    def Minv(v):
        y = np.empty(n); yL = luL.solve(v[iL]); y[iL] = yL; y[iG] = luG.solve(v[iG] - AGL @ yL); return y
    b = np.random.default_rng(1).standard_normal(n); x, g, res = fgmres(lambda v: A @ v, b, Minv, rtol=rtol, m=120)
    return g, res

alpha = 2e11
for pkgL in (None, 1e-10, 1e-9):
    A, P, isG = system(alpha, pkgL); iG = np.where(isG)[0]; PG = P[iG][:, iG].toarray(); lam = np.linalg.eigvalsh((PG + PG.T) / 2)
    tag = 'no inductance (round-2 family)' if pkgL is None else f'package L = {pkgL*1e9:.1f} nH per pad (alpha L = {alpha*pkgL:.0f} ohm against 0.02 ohm)'
    print(f'[{tag}] nodal-companion mesh block: n={len(iG)}, min eig {lam[0]:.2e} > 0: {lam[0] > 0}, cond_2 = {lam[-1]/lam[0]:.2e}')
    g, res = b1_its(A, P, isG); out = [f'same alpha: {g}']
    for f in (2, 4, 10, 100):
        _, P2, _ = system(alpha / f, pkgL); g2, r2 = b1_its(A, P2, isG); out.append(f'h x{f}: {g2}')
        _, P2, _ = system(alpha * f, pkgL); g2, r2 = b1_its(A, P2, isG); out.append(f'h /{f}: {g2}')
    print('   B1 outer iterations to 1e-10, mesh factor built at ' + ' | '.join(out))
    if pkgL is not None:
        Am, Pm, isGm = system(alpha, pkgL, 'MNA'); iGm = np.where(isGm)[0]; PGm = Pm[iGm][:, iGm].toarray(); lm = np.linalg.eigvalsh((PGm + PGm.T) / 2)
        gm, rm = b1_its(Am, Pm, isGm)
        print(f'   MNA mesh block: n={len(iGm)} (+{len(iGm)-len(iG)} currents and supply nodes), negative eigenvalues: {(lm < 0).sum()}, '
              f'cond_2 = {max(abs(lm))/min(abs(lm)):.2e}; B1 outer iterations (LU of the indefinite block): {gm}')
print(f'[{time.time()-t0:.1f} s]')
