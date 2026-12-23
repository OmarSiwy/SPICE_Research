"""X1b: what replaces the exact rail-mesh solve inside the rail-torn preconditioner (round-1 A2's kill experiment, plus
a new 'rung-interpolated' mesh preconditioner). Outer solver: flexible GMRES in f64 on the exact matrix, to 1e-10.
Variants of the P_GG solve:  exact f64 factor | f32 factor (no refinement) | f32 Jacobi-PCG to 1e-2 / 1e-3 |
one or two AMG V-cycles | AMG-PCG to 1e-3 | factor of a neighbouring step-size rung | weighted pair of ladder rungs.
Counts: outer iterations, inner work in multiply-adds. Run: python3 -I x1b_mesh_solvers.py
"""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla
import pyamg
from rails import build

def fgmres(Aop, b, Minv, rtol=1e-10, m=80):
    n = b.size; V = np.zeros((m + 1, n)); Z = np.zeros((m, n)); H = np.zeros((m + 1, m))
    beta = np.linalg.norm(b); V[0] = b / beta
    for j in range(m):
        Z[j] = Minv(V[j]); w = Aop(Z[j])
        for i in range(j + 1):
            H[i, j] = V[i] @ w; w -= H[i, j] * V[i]
        H[j + 1, j] = np.linalg.norm(w); V[j + 1] = w / H[j + 1, j]
        e1 = np.zeros(j + 2); e1[0] = beta
        y, *_ = np.linalg.lstsq(H[:j + 2, :j + 1], e1, rcond=None)
        r = np.linalg.norm(H[:j + 2, :j + 1] @ y - e1) / beta
        if r < rtol: break
    x = Z[:j + 1].T @ y
    return x, j + 1, np.linalg.norm(Aop(x) - b) / beta

def pcg32(P32, d32, r, rtol, maxit=2000):
    """Jacobi-preconditioned CG, every array float32. returns x, iterations"""
    r = r.astype(np.float32); x = np.zeros_like(r); z = r / d32; p = z.copy(); rz = float(r @ z); n0 = float(np.linalg.norm(r))
    for k in range(maxit):
        Ap = P32 @ p; a = np.float32(rz / float(p @ Ap)); x += a * p; r -= a * Ap
        if float(np.linalg.norm(r)) < rtol * n0: return x, k + 1
        z = r / d32; rz2 = float(r @ z); p = z + np.float32(rz2 / rz) * p; rz = rz2
    return x, maxit

nx = ny = 40; alpha = 2e11
A, Plin, isG = build(nx, ny, alpha=alpha); n = A.shape[0]
iG = np.where(isG)[0]; iL = np.where(~isG)[0]
ALL = A[iL][:, iL].tocsc(); AGL = A[iG][:, iL].tocsr(); PGG = Plin[iG][:, iG].tocsc()
luL = sla.splu(ALL, permc_spec='MMD_AT_PLUS_A', diag_pivot_thresh=0.0); SL = luL.L.nnz + luL.U.nnz
luG = sla.splu(PGG, permc_spec='MMD_AT_PLUS_A', diag_pivot_thresh=0.0); SG = luG.L.nnz + luG.U.nnz
b = np.random.default_rng(1).standard_normal(n); Aop = lambda v: A @ v
nG = len(iG); nnzP = PGG.nnz
print(f'40x40 base: n={n}, rail nodes {nG}, nnz(A)={A.nnz}, nnz(P_GG)={nnzP}, nnz(LU_L)={SL}, nnz(LU_G)={SG}')
lam = np.linalg.eigvalsh(PGG.toarray()); print(f'rail block: SPD, cond_2 = {lam[-1]/lam[0]:.3e} (alpha C on the diagonal); at DC (alpha=0):', end=' ')
P0 = build(nx, ny, alpha=0.0)[1][iG][:, iG]; l0 = np.linalg.eigvalsh(P0.toarray()); print(f'cond_2 = {l0[-1]/l0[0]:.3e}')

work = [0.0]
def mk(railsolve):
    def Minv(v):
        y = np.empty(n); yL = luL.solve(v[iL]); y[iL] = yL; y[iG] = railsolve(v[iG] - AGL @ yL); return y
    return Minv
def run(name, railsolve, per_outer_note=''):
    work[0] = 0.0
    x, g, res = fgmres(Aop, b, mk(railsolve))
    tot = g * (SL + A.nnz) + work[0]
    print(f'  {name:44s} outer its {g:3d}  true res {res:.1e}  rail work {work[0]:.3e}  total/nnz(A) = {tot/A.nnz:7.1f} {per_outer_note}')
    return g

def exact(v): work[0] += SG; return luG.solve(v)
g0 = run('exact f64 rail factor', exact)
lu32 = sla.splu(PGG.astype(np.float32), permc_spec='MMD_AT_PLUS_A', diag_pivot_thresh=0.0)
def f32fac(v): work[0] += SG; return lu32.solve(v.astype(np.float32)).astype(np.float64)
run('f32 rail factor, no refinement', f32fac)
P32 = PGG.astype(np.float32).tocsr(); d32 = P32.diagonal()
for tol in (1e-2, 1e-3):
    its = []
    def jpcg(v, tol=tol):
        x, k = pcg32(P32, d32, v, tol); its.append(k); work[0] += k * (nnzP + 5 * nG); return x.astype(np.float64)
    run(f'f32 Jacobi-PCG to {tol:.0e}', jpcg); print(f'      inner CG its per outer: mean {np.mean(its):.0f}, max {max(its)}')
ml = pyamg.smoothed_aggregation_solver(sp.csr_matrix(PGG), max_coarse=50)
oc = ml.operator_complexity(); cc = ml.cycle_complexity()
print(f'  AMG (smoothed aggregation): levels {len(ml.levels)}, operator complexity {oc:.2f}, cycle complexity {cc:.2f} (work units of nnz(P_GG) per V-cycle)')
for nv in (1, 2):
    def vc(v, nv=nv):
        x = np.zeros_like(v)
        for _ in range(nv): x = ml.solve(v, x0=x, maxiter=1, cycle='V', tol=1e-30)
        work[0] += nv * cc * nnzP; return x.astype(np.float32).astype(np.float64)   # result rounded through f32
    run(f'{nv} AMG V-cycle(s), result rounded to f32', vc)
its = []
def amgpcg(v):
    res = []; x = ml.solve(v, tol=1e-3, accel='cg', residuals=res, maxiter=50); k = len(res) - 1; its.append(k)
    work[0] += k * (cc * nnzP + nnzP + 5 * nG); return x.astype(np.float32).astype(np.float64)
run('AMG-PCG to 1e-3, result rounded to f32', amgpcg); print(f'      inner PCG its per outer: mean {np.mean(its):.1f}')

# ---- step-size rungs: one stored rail factor serving another alpha; and a weighted pair of ladder rungs ----
print('\n[rungs] rail preconditioner built at other step sizes (a = alpha C scale); outer FGMRES its to 1e-10')
def rail_at(a): return build(nx, ny, alpha=a)[1][iG][:, iG].tocsc()
def scal_bounds(a, rungs, w):
    lamv = np.logspace(-8, 8, 4001)    # f(lam) = (1 + a lam) * sum_k w_k / (1 + a_k lam): eigenvalues of M^-1 P for commuting G, C
    f = (1 + a * lamv) * sum(wk / (1 + ak * lamv) for wk, ak in zip(w, rungs)); return f.min(), f.max()
for r in (2.0, 4.0, 16.0):
    a1, a2 = alpha / np.sqrt(r), alpha * np.sqrt(r)
    f1 = sla.splu(rail_at(a1), permc_spec='MMD_AT_PLUS_A', diag_pivot_thresh=0.0); f2 = sla.splu(rail_at(a2), permc_spec='MMD_AT_PLUS_A', diag_pivot_thresh=0.0)
    w1 = (1 / alpha - 1 / a2) / (1 / a1 - 1 / a2); w2 = 1 - w1
    def one(v): work[0] += SG; return f1.solve(v)
    def pair(v): work[0] += 2 * SG; return w1 * f1.solve(v) + w2 * f2.solve(v)
    lo1, hi1 = scal_bounds(1.0, [1 / np.sqrt(r)], [1.0]); lo2, hi2 = scal_bounds(1.0, [1 / np.sqrt(r), np.sqrt(r)], [w1, w2])
    g1 = run(f'ladder ratio {r:4.0f}: nearest rung only (mismatch {np.sqrt(r):.2f})', one, f'| scalar spectrum [{lo1:.3f},{hi1:.3f}]')
    g2 = run(f'ladder ratio {r:4.0f}: weighted pair (w={w1:.3f},{w2:.3f})', pair, f'| scalar spectrum [{lo2:.3f},{hi2:.3f}]')
print('  (exact-rung reference: outer its', g0, ')')
