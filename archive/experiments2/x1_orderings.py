"""X1: a fairer baseline for A1 (rail-torn Krylov). Same synthetic family as round 1 (rails.build),
but the full matrix, the L block and the rail block are each factored under several orderings:
COLAMD (round 1), MMD on A+A^T (minimum degree, the KLU/AMD analogue), METIS nested dissection (pymetis),
and a constrained 'mesh-last' order. Reports multiply-adds F, nnz(L+U), share of F in wide columns
(GEMM-shaped work), and the dependency depth (critical path in columns). Counts only.
Run: python3 -I x1_orderings.py
"""
import sys, time, os
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla
import pymetis
import functools
print = functools.partial(print, flush=True)
from rails import build

def nd_perm(S):
    S = sp.csr_matrix(S); S = S + S.T; S.setdiag(0); S.eliminate_zeros()
    adj = [S.indices[S.indptr[i]:S.indptr[i+1]] for i in range(S.shape[0])]
    perm, iperm = pymetis.nested_dissection(adjacency=adj)
    return np.asarray(perm)

def stats(A, how, perm=None):
    """returns dict(F, S, wide shares, depth). how: 'COLAMD' | 'MMD_AT_PLUS_A' | 'ND' | 'GIVEN'"""
    A = sp.csc_matrix(A); n = A.shape[0]
    if how in ('COLAMD', 'MMD_AT_PLUS_A'):
        lu = sla.splu(A, permc_spec=how, diag_pivot_thresh=(1.0 if how == 'COLAMD' else 0.0))
    else:
        p = nd_perm(A) if how == 'ND' else perm
        lu = sla.splu(sp.csc_matrix(A[p][:, p]), permc_spec='NATURAL', diag_pivot_thresh=0.0)
    L = lu.L.tocsc(); U = lu.U.tocsc()
    Lc = np.diff(L.indptr).astype(float); Ur = np.diff(lu.U.tocsr().indptr).astype(float)
    Fj = (Lc - 1) * (Ur - 1)
    F = float(Fj.sum()); S = int(L.nnz + U.nnz)
    w = np.minimum(Lc, Ur)
    share = {k: float(Fj[w >= k].sum() / max(F, 1)) for k in (16, 64, 256)}
    # dependency depth: column j waits for every k<j with U[k,j] != 0
    lev = np.zeros(n, np.int32); ip, ix = U.indptr, U.indices
    for j in range(n):
        r = ix[ip[j]:ip[j+1]]; r = r[r < j]
        lev[j] = 1 + (lev[r].max() if r.size else 0)
    return dict(F=F, S=S, share=share, depth=int(lev.max()), lu=lu, wmax=int(w.max()))

def gm(A, b, Minv, rtol):
    cnt = [0]
    def cb(_): cnt[0] += 1
    x, info = sla.gmres(A, b, M=Minv, rtol=rtol, atol=0.0, restart=300, maxiter=3, callback=cb, callback_type='pr_norm')
    return cnt[0]

def case(nx, ny, label, hows=('COLAMD', 'MMD_AT_PLUS_A', 'ND'), **kw):
    A, Plin, isG = build(nx, ny, **kw); n = A.shape[0]
    iG = np.where(isG)[0]; iL = np.where(~isG)[0]
    ALL = A[iL][:, iL].tocsc(); PGG = Plin[iG][:, iG].tocsc(); AGL = A[iG][:, iL].tocsr()
    print(f'\n[{label}] n={n} rails={len(iG)} other={len(iL)} nnz(A)={A.nnz}')
    best = {}
    for nm, M in (('full', A), ('L-block', ALL), ('rail', PGG)):
        for how in hows:
            t0 = time.time(); s = stats(M, how); dt = time.time() - t0
            print(f'  {nm:8s} {how:14s} F={s["F"]:.3e} nnz(L+U)={s["S"]:9d} F/n={s["F"]/M.shape[0]:7.0f} F/nnz={s["F"]/s["S"]:6.1f} '
                  f'depth={s["depth"]:5d} widest={s["wmax"]:4d} F-share(w>=16/64/256)={s["share"][16]:.2f}/{s["share"][64]:.2f}/{s["share"][256]:.2f}')
            if nm not in best or s['F'] + s['S'] < best[nm]['F'] + best[nm]['S']: best[nm] = dict(s, how=how)
    # (a constrained 'mesh-last' order makes the trailing block the dense Schur complement on all rail nodes:
    #  (2/3) nG^3 multiply-adds; it is not factored here, only counted)
    print(f'  full     mesh-last (count only): trailing dense block {len(iG)} -> (2/3) m^3 = {2/3*len(iG)**3:.2e} multiply-adds', flush=True)
    # A1 iteration counts (ordering independent) and the restated ratio
    luL, luG = best['L-block']['lu'], best['rail']['lu']
    hL, hG = best['L-block']['how'], best['rail']['how']
    def solveL(v):
        if hL == 'ND': p = solveL.p; y = np.empty_like(v); y[p] = luL.solve(v[p]); return y
        return luL.solve(v)
    def solveG(v):
        if hG == 'ND': p = solveG.p; y = np.empty_like(v); y[p] = luG.solve(v[p]); return y
        return luG.solve(v)
    if hL == 'ND': solveL.p = nd_perm(ALL)
    if hG == 'ND': solveG.p = nd_perm(PGG)
    def Minv(v):
        y = np.empty(n); yL = solveL(v[iL]); y[iL] = yL; y[iG] = solveG(v[iG] - AGL @ yL); return y
    b = np.random.default_rng(1).standard_normal(n)
    M = sla.LinearOperator((n, n), matvec=Minv)
    res = {}
    for rtol in (1e-6, 1e-10):
        g = gm(A, b, M, rtol)
        cost = best['L-block']['F'] + g * (best['L-block']['S'] + best['rail']['S'] + A.nnz)
        res[rtol] = (g, cost)
    fb = best['full']
    print(f'  best full: {fb["how"]}  F+S={fb["F"]+fb["S"]:.3e};  best L: {hL}; best rail: {hG} (rail F={best["rail"]["F"]:.2e}, once per rung)')
    for rtol, (g, cost) in res.items():
        print(f'  A1 at {rtol:.0e}: g={g}, cost={cost:.3e} -> {(fb["F"]+fb["S"])/cost:5.1f}x fewer than best-ordered full refactor+solve '
              f'| cost/nnz(A) = {cost/A.nnz:5.1f} (full: {(fb["F"]+fb["S"])/A.nnz:6.1f})')
    return best

t0 = time.time()
case(40, 40, 'base 40x40, coupling caps p=0.3')
case(40, 40, '40x40, coupling caps on every neighbour pair', p_cc=1.0)
case(70, 70, '70x70', hows=('MMD_AT_PLUS_A', 'ND'))
if '--big' in sys.argv:
    case(110, 110, '110x110', hows=('ND',))
print(f'\n[{time.time()-t0:.1f} s]')
