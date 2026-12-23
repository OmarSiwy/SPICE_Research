"""X3b: low-precision factor + f64 residual, iterations to a relative residual of 1e-12.
 (a) rail mesh block (SPD) and (b) the full synthetic Jacobian: f32 sparse LU (SuperLU single) as the solver of
     plain iterative refinement and as the preconditioner of f64 GMRES (GMRES-IR).
 (c) f16: dense factor in IEEE half (numpy float16, equilibrated) on small instances, same two uses.
Run: python3 -I x3b_ir.py
"""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla
from rails import build
from x1b_fgmres import fgmres

def ir(A, b, solve, tol=1e-12, maxit=40):
    """stop on the normwise backward error eta = |b-Ax|_inf / (|A|_inf |x|_inf + |b|_inf) <= tol; r is scaled to unit size before the narrow solve"""
    x = np.zeros_like(b); nA = abs(A).sum(axis=1).max(); nb = np.abs(b).max(); hist = []
    for k in range(maxit):
        r = b - A @ x; eta = np.abs(r).max() / (nA * np.abs(x).max() + nb); hist.append(eta)
        if eta <= tol: return k, hist
        if not np.isfinite(eta) or eta > 1e6: return None, hist
        s = np.abs(r).max(); x = x + s * solve(r / s)
    return None, hist
def cond1(A, lu):
    n = A.shape[0]
    inv = sla.LinearOperator((n, n), matvec=lu.solve, rmatvec=lambda v: lu.solve(v, 'T'))
    return sla.onenormest(inv) * abs(A).sum(axis=0).max()
def report(nm, A, solve_lo, kappa):
    n = A.shape[0]; b = np.random.default_rng(3).standard_normal(n)
    k, hist = ir(A, b, solve_lo); rho = hist[2] / hist[1] if len(hist) > 2 else float('nan')
    x, g, res = fgmres(lambda v: A @ v, b, solve_lo, rtol=1e-12, m=40)
    print(f'  {nm:58s} kappa_1~{kappa:8.1e}  IR its {str(k) if k is not None else "FAIL":>4s} (rate {rho:.1e}, best eta {min(hist):.0e})  GMRES-IR its {g:3d} (res/|b| {res:.0e})')

print('f32 sparse factor, f64 residual:')
for label, kw in (('rail block P_GG, h=10ps (alpha=2e11)', dict(alpha=2e11)), ('rail block P_GG, DC (alpha=0)', dict(alpha=0.0))):
    A, Plin, isG = build(40, 40, **kw); iG = np.where(isG)[0]; P = Plin[iG][:, iG].tocsc()
    lu64 = sla.splu(P, permc_spec='MMD_AT_PLUS_A'); lu32 = sla.splu(P.astype(np.float32), permc_spec='MMD_AT_PLUS_A')
    report(label, P, lambda r: lu32.solve(r.astype(np.float32)).astype(np.float64), cond1(P, lu64))
for label, kw in (('full Jacobian 40x40, h=10ps (alpha=2e11)', dict(alpha=2e11)), ('full Jacobian, h=1ns (alpha=2e9)', dict(alpha=2e9)),
                  ('full Jacobian, h=1us (alpha=2e6)', dict(alpha=2e6)), ('full Jacobian, DC (alpha=0) + gmin 1e-12', dict(alpha=0.0)),
                  ('full Jacobian, all cells in the high-gain region, h=10ps', dict(alpha=2e11, f_sw=1.0))):
    A, Plin, isG = build(40, 40, **kw); A = (A + 1e-12 * sp.identity(A.shape[0])).tocsc()
    try:
        lu64 = sla.splu(A, permc_spec='MMD_AT_PLUS_A'); kap = cond1(A, lu64)
        lu32 = sla.splu(A.astype(np.float32), permc_spec='MMD_AT_PLUS_A')
        report(label, A, lambda r: lu32.solve(r.astype(np.float32)).astype(np.float64), kap)
    except RuntimeError as e:
        print(f'  {label:58s} f32 factor failed: {e}')

def lu16(A, dt=np.float16):
    """dense LU with partial pivoting, every operation in dtype dt; A equilibrated by the caller"""
    A = A.astype(dt).copy(); n = A.shape[0]; piv = np.arange(n)
    for j in range(n - 1):
        p = j + int(np.argmax(np.abs(A[j:, j])))
        if p != j: A[[j, p]] = A[[p, j]]; piv[[j, p]] = piv[[p, j]]
        A[j + 1:, j] = A[j + 1:, j] / A[j, j]
        A[j + 1:, j + 1:] = A[j + 1:, j + 1:] - np.outer(A[j + 1:, j], A[j, j + 1:]).astype(dt)
    return A, piv
def solve16(LU, piv, r, dt=np.float16):
    n = LU.shape[0]; y = r[piv].astype(dt)
    for i in range(1, n): y[i] = y[i] - dt(np.dot(LU[i, :i].astype(np.float32), y[:i].astype(np.float32)))
    for i in range(n - 1, -1, -1): y[i] = (y[i] - dt(np.dot(LU[i, i + 1:].astype(np.float32), y[i + 1:].astype(np.float32)))) / LU[i, i]
    return y.astype(np.float64)
print('\nf16 dense factor (IEEE half, equilibrated), f64 residual; and the same code in f32 for comparison:')
t0 = time.time()
for label, getA in (('rail block 16x16 mesh (512 nodes), h=10ps', lambda: (lambda B: B[1][np.where(B[2])[0]][:, np.where(B[2])[0]].toarray())(build(16, 16))),
                    ('full Jacobian 8x8 cells (449 unknowns), h=10ps', lambda: build(8, 8)[0].toarray()),
                    ('full Jacobian 8x8 cells, h=1us (alpha=2e6)', lambda: build(8, 8, alpha=2e6)[0].toarray())):
    A = getA(); n = A.shape[0]
    dr = 1 / np.sqrt(np.abs(A).max(axis=1)); As = A * dr[:, None]; dc = 1 / np.abs(As).max(axis=0); As = As * dc[None, :]      # row/column equilibration
    kap = np.linalg.cond(As, 1)
    for dt, nm in ((np.float16, 'f16'), (np.float32, 'f32')):
        with np.errstate(all='ignore'):
            LU, piv = lu16(As, dt)
            ok = bool(np.all(np.isfinite(LU.astype(np.float64))))
            if ok: report(f'{label} [{nm}]', sp.csr_matrix(As), lambda r, LU=LU, piv=piv, dt=dt: solve16(LU, piv, r, dt), kap)
            else: print(f'  {label} [{nm}]: factor overflowed')
print(f'[{time.time()-t0:.1f} s for the dense half-precision part]')
