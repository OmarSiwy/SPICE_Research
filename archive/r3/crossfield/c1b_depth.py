"""C1b: three cross-field attacks on the dependency chain (the open H2 problem), counted on the rails.py family.
 (1) selective inversion (Raghavan; Yamazaki et al. ICPP'20 'InvertDiag'): invert supernode diagonal blocks so a
     triangular solve is one GEMV per supernode. Depth = supernodal levels, not columns. 'Relaxed' = also merge
     elimination-tree chains into dense blocks of at most B columns (fill for depth).
 (2) block-Jacobi cells (explicit 5x5 inverses, one batched GEMV) instead of the exact cell-block factor, with the mesh
     solved exactly or by a Chebyshev-smoothed V-cycle: outer flexible-GMRES iterations and dependent steps per Newton.
 (3) Newton-Schulz X <- X(2I - SX): GEMM-only refresh of a front inverse, warm-started from the previous Newton
     iterate's inverse (Pan-Reif-type iteration). Iterations against the size of the device change.
Run: python3 -I c1b_depth.py
"""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla
import pymetis, pyamg
from rails import build
from x1b_fgmres import fgmres

def nd_perm(S):
    S = sp.csr_matrix(S); S = S + S.T; S.setdiag(0); S.eliminate_zeros()
    adj = [S.indices[S.indptr[i]:S.indptr[i+1]] for i in range(S.shape[0])]
    return np.asarray(pymetis.nested_dissection(adjacency=adj)[0])

def depth_report(name, M, how):
    M = sp.csc_matrix(M); n = M.shape[0]
    if how == 'ND': p = nd_perm(M); lu = sla.splu(sp.csc_matrix(M[p][:, p]), permc_spec='NATURAL', diag_pivot_thresh=0.0)
    else: lu = sla.splu(M, permc_spec=how, diag_pivot_thresh=0.0)
    L = sp.csc_matrix(lu.L); L.sort_indices(); ip, ix = L.indptr, L.indices
    struct = [ix[ip[j]:ip[j+1]][ix[ip[j]:ip[j+1]] > j] for j in range(n)]
    parent = np.array([s[0] if s.size else -1 for s in struct])
    out = []
    for B in (0, 1, 8, 32, 64):          # 0 = columns, 1 = fundamental supernodes, >1 = relaxed chains up to B columns
        grp = np.zeros(n, np.int64); g = 0; size = 1; fill = 0; cur = set(struct[0].tolist()) if n else set()
        starts = [0]
        for j in range(1, n):
            chain = parent[j - 1] == j
            fund = chain and struct[j - 1].size == struct[j].size + 1
            if B >= 1 and chain and (fund or size < B): size += 1
            else: g += 1; size = 1; starts.append(j)
            grp[j] = g
        starts.append(n); nnz_new = 0
        for a, b in zip(starts[:-1], starts[1:]):           # union structure of a merged block, counted from its last column back
            u = set()
            for j in range(b - 1, a - 1, -1):
                u |= set(struct[j].tolist()); u.discard(j); nnz_new += len([r for r in u if r > j]) + 1
        lev = np.ones(g + 1, np.int32)
        for j in range(n):
            r = grp[struct[j]]; r = r[r != grp[j]]
            if r.size: np.maximum.at(lev, r, lev[grp[j]] + 1)
        out.append((B, int(lev.max()), g + 1, nnz_new / L.nnz))
    s = ' | '.join((('columns' if B == 0 else 'fundamental supernodes' if B == 1 else f'relaxed B={B}') + f': depth {d}' + ('' if B == 0 else f', {ng} blocks, nnz x{f:.2f}')) for B, d, ng, f in out)
    print(f'  {name:28s} nnz(L)={L.nnz:7d}  {s}')

t0 = time.time()
for nx in (40, 70):
    A, Plin, isG = build(nx, nx, alpha=2e11); iG = np.where(isG)[0]; iL = np.where(~isG)[0]
    print(f'\n(1) selective inversion, {nx}x{nx} (L-solve depth; the U solve is the same by symmetry of the pattern)')
    depth_report('mesh block, ND', Plin[iG][:, iG], 'ND'); depth_report('cell block, MMD', A[iL][:, iL], 'MMD_AT_PLUS_A')
    depth_report('cell block, ND', A[iL][:, iL], 'ND'); depth_report('full matrix, ND', A, 'ND')
print(f'  [{time.time() - t0:.1f} s]')

# ---------------- (2) block-Jacobi cells ----------------
print('\n(2) cell preconditioner inside the torn FGMRES (outer its to 1e-10); dependent steps per Newton iteration')
for nx in (40, 70):
    A, Plin, isG = build(nx, nx, alpha=2e11); n = A.shape[0]; iG = np.where(isG)[0]; iL = np.where(~isG)[0]; per = 7
    ALL = A[iL][:, iL].tocsc(); AGL = A[iG][:, iL].tocsr(); P = sp.csr_matrix(Plin[iG][:, iG])
    cell = np.minimum(iL // per, nx * nx); co = ALL.tocoo(); m = cell[co.row] == cell[co.col]
    Dblk = sp.csc_matrix((co.data[m], (co.row[m], co.col[m])), shape=ALL.shape)
    luL = sla.splu(ALL, permc_spec='MMD_AT_PLUS_A', diag_pivot_thresh=0.0); luD = sla.splu(Dblk, permc_spec='NATURAL', diag_pivot_thresh=0.0)
    luG = sla.splu(sp.csc_matrix(P), permc_spec='MMD_AT_PLUS_A', diag_pivot_thresh=0.0)
    ml = pyamg.smoothed_aggregation_solver(P, max_coarse=50, presmoother=('chebyshev', {'degree': 3}), postsmoother=('chebyshev', {'degree': 3})); nlv = len(ml.levels)
    Noff = (ALL - Dblk).tocsr()
    def bj(k):
        def f(v):
            y = luD.solve(v)
            for _ in range(k - 1): y = luD.solve(v - Noff @ y)
            return y
        return f
    vc = lambda v: ml.solve(v, x0=np.zeros_like(v), maxiter=1, cycle='V', tol=1e-30)
    b = np.random.default_rng(1).standard_normal(n); Aop = lambda v: A @ v
    print(f'  {nx}x{nx}: blocks of {int(np.bincount(cell).max())} unknowns, {int(m.sum())}/{ALL.nnz} cell-block entries inside blocks')
    for cn, cs, cdepth in (('exact cell factor (MMD), column solves', luL.solve, None), ('block-Jacobi cells, 1 sweep', bj(1), 1), ('block-Jacobi cells, 2 sweeps', bj(2), 3), ('block-Jacobi cells, 4 sweeps', bj(4), 7)):
        for mn, ms, mdepth in (('exact mesh factor', luG.solve, None), (f'AMG V-cycle Chebyshev-3', vc, nlv * 10)):
            def Minv(v):
                y = np.empty(n); yL = cs(v[iL]); y[iL] = yL; y[iG] = ms(v[iG] - AGL @ yL); return y
            g = fgmres(Aop, b, Minv, m=150)[1]
            print(f'      {cn:40s} + {mn:26s}: outer its {g:3d}' + ('' if (cdepth is None or mdepth is None) else f'   dependent kernel steps per Newton = {g} x ({cdepth} + {mdepth} + 2) = {g * (cdepth + mdepth + 2)}'))

# ---------------- (3) Newton-Schulz warm start on the top front ----------------
print('\n(3) Newton-Schulz refresh of a front inverse (top nested-dissection separator of the full 40x40 matrix)')
nx = 40; A0, _, _ = build(nx, nx, alpha=2e11); n = A0.shape[0]; p = nd_perm(A0)
lu = sla.splu(sp.csc_matrix(A0[p][:, p]), permc_spec='NATURAL', diag_pivot_thresh=0.0); L = sp.csc_matrix(lu.L); cnt = np.diff(L.indptr)
w = 1
while n - w - 1 >= 0 and cnt[n - w - 1] == cnt[n - w] + 1: w += 1
T = p[n - w:]; I = p[:n - w]
def front(A):
    A = sp.csc_matrix(A); luI = sla.splu(sp.csc_matrix(A[I][:, I]), permc_spec='MMD_AT_PLUS_A', diag_pivot_thresh=0.0)
    return A[T][:, T].toarray() - A[T][:, I] @ luI.solve(A[I][:, T].toarray())
S0 = front(A0); X0 = np.linalg.inv(S0)
print(f'  front width w = {w}, cond_2 = {np.linalg.cond(S0):.2e}; dense LU depth = {w} columns, (2/3) w^3 = {2/3*w**3:.2e} flops; one Newton-Schulz step = 2 GEMMs = {4*w**3:.2e} flops')
def ns(S, X, tol=1e-12, maxit=200):
    Iw = np.eye(S.shape[0]); r0 = np.linalg.norm(Iw - S @ X, 2)
    for k in range(maxit):
        R = Iw - S @ X; r = np.linalg.norm(R, 2)
        if r < tol: return k, r0, r
        if not np.isfinite(r) or r > 1e6: return -1, r0, r
        X = X + X @ R
    return maxit, r0, r
k, r0, r = ns(S0, S0.T / (np.linalg.norm(S0, 1) * np.linalg.norm(S0, np.inf))); print(f'  cold start X0 = S^T/(|S|_1 |S|_inf): {k} steps (initial residual {r0:.6f})')
for lab, kw in (('all device conductances x(1+1e-3)', dict(dev_scale=1.001)), ('x(1+1e-2)', dict(dev_scale=1.01)), ('x(1+1e-1)', dict(dev_scale=1.1)), ('x2', dict(dev_scale=2.0)),
                ('about 1.5% of cells change state', dict(f_sw=0.16)), ('about 7% change state', dict(f_sw=0.20)), ('step size halves (alpha x2)', dict(alpha=4e11)), ('step size x10 (alpha /10)', dict(alpha=2e10))):
    kw2 = dict(alpha=2e11); kw2.update(kw); S1 = front(build(nx, nx, **kw2)[0]); k, r0, r = ns(S1, X0)
    rel = np.linalg.norm(S1 - S0, 2) / np.linalg.norm(S0, 2)
    print(f'  warm start after: {lab:36s} |dS|/|S| = {rel:.1e}  initial |I - S X0|_2 = {r0:.2e}  ->  ' + (f'{k} steps = {2*k} GEMMs, {6*k:.0f}x the flops of one dense LU, final residual {r:.1e}' if k >= 0 else 'DIVERGES (fall back to LU)'))
print(f'  [{time.time() - t0:.1f} s total]')
