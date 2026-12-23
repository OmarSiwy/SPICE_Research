"""F2: what replaces the triangular solves inside B1's flexible GMRES, counted in DEPENDENT STEPS.
B1 preconditioner M = [[A_LL, 0], [A_GL, P_GG]] (cells / rail mesh) on the round-1 synthetic family (rails.py).
Each block solve is replaced in turn; outer FGMRES (f64, exact matrix) runs to 1e-10 and the count at 1e-6 is read off.
Depth unit: one level of a level schedule, or one sparse/dense matrix-vector product. Per outer iteration:
  depth = d(M_L) + 1 [A_GL product] + d(M_G) + 1 [A product] + 3 [batched dots, update, norm].
Run: python3 -I f2_depth.py <nx> <cells|rails|combo>
"""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(1, '/home/claude/work/experiments2')
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla
import pyamg
from rails import build
from common import lu_stats, fgmres, tri_levels
import functools
print = functools.partial(print, flush=True)
ORTHO = 3

def fg(Aop, b, Minv, m=150):
    """fgmres with residual history: returns (its to 1e-6, its to 1e-10, true residual)."""
    n = b.size; V = np.zeros((m + 1, n)); Z = np.zeros((m, n)); H = np.zeros((m + 1, m)); beta = np.linalg.norm(b); V[0] = b / beta
    i6 = None
    for j in range(m):
        Z[j] = Minv(V[j]); w = Aop(Z[j])
        if not np.all(np.isfinite(w)): return None, None, np.inf
        for i in range(j + 1):
            H[i, j] = V[i] @ w; w -= H[i, j] * V[i]
        H[j + 1, j] = np.linalg.norm(w); V[j + 1] = w / max(H[j + 1, j], 1e-300)
        e1 = np.zeros(j + 2); e1[0] = beta; y, *_ = np.linalg.lstsq(H[:j + 2, :j + 1], e1, rcond=None)
        r = np.linalg.norm(H[:j + 2, :j + 1] @ y - e1) / beta
        if i6 is None and r < 1e-6: i6 = j + 1
        if r < 1e-10: break
    else:
        return i6, None, r
    x = Z[:j + 1].T @ y
    return i6, j + 1, float(np.linalg.norm(Aop(x) - b) / beta)

def sub_dense(A, S, pos):
    """dense A[S][:, S] from csr A without scipy fancy indexing (pos is a scratch array of -1)."""
    ip, ix, dv = A.indptr, A.indices, A.data; k = S.size
    st = ip[S]; ln = ip[S + 1] - st; tot = int(ln.sum())
    offs = np.repeat(st - np.concatenate(([0], np.cumsum(ln)[:-1])), ln) + np.arange(tot)
    cols = ix[offs]; pos[S] = np.arange(k); cl = pos[cols]; keep = cl >= 0
    D = np.zeros((k, k)); D[np.repeat(np.arange(k), ln)[keep], cl[keep]] = dv[offs][keep]; pos[S] = -1
    return D

def isai(A, pat):
    """left incomplete sparse approximate inverse: row i of M lives on pat[i] =: S and satisfies (M A)[i, S] = e_i[S].
    returns M (csr), max |S|, sum |S|^3 (setup flops, order of magnitude)."""
    A = sp.csr_matrix(A); pat = sp.csr_matrix(pat); pat.sort_indices(); n = A.shape[0]; pos = np.full(n, -1)
    data = np.empty(pat.nnz); pp, pi = pat.indptr, pat.indices; smax = 0; cub = 0.0
    for i in range(n):
        S = pi[pp[i]:pp[i + 1]]; k = S.size; smax = max(smax, k); cub += k ** 3
        D = sub_dense(A, S, pos); e = np.zeros(k); e[np.searchsorted(S, i)] = 1.0
        data[pp[i]:pp[i + 1]] = np.linalg.solve(D.T, e)
    return sp.csr_matrix((data, pi.copy(), pp.copy()), shape=(n, n)), smax, cub

def fsai(A, p):
    """factorised sparse approximate inverse of SPD A on the lower pattern of A^p: A^-1 ~ G^T G."""
    A = sp.csr_matrix(A); B = sp.csr_matrix((np.ones(A.nnz), A.indices, A.indptr), shape=A.shape); Pp = B.copy()
    for _ in range(p - 1): Pp = sp.csr_matrix(Pp @ B)
    pat = sp.tril(Pp).tocsr(); pat.sort_indices(); n = A.shape[0]; pos = np.full(n, -1)
    data = np.empty(pat.nnz); pp, pi = pat.indptr, pat.indices
    for i in range(n):
        S = pi[pp[i]:pp[i + 1]]; D = sub_dense(A, S, pos); e = np.zeros(S.size); e[-1] = 1.0
        g = np.linalg.solve(D, e); data[pp[i]:pp[i + 1]] = g / np.sqrt(g[-1])
    return sp.csr_matrix((data, pi.copy(), pp.copy()), shape=(n, n))

def powpat(A, p):
    A = sp.csr_matrix(A); B = sp.csr_matrix((np.ones(A.nnz), A.indices, A.indptr), shape=A.shape); Pp = B.copy()
    for _ in range(p - 1): Pp = sp.csr_matrix(Pp @ B)
    return Pp

def snode_levels(T, lower=True, leaf=0):
    """height of the supernodal dependency DAG of a triangular factor (T csc lower, or csr upper passed as its transpose).
    fundamental supernodes: column j+1 joins j when struct(j) = {j} + struct(j+1).  leaf > 0: bottom subtrees with at most
    'leaf' columns become one dense inverted block.  Solve depth with inverted diagonal blocks = 2 * height - 1."""
    T = sp.csc_matrix(T); T.sort_indices(); n = T.shape[0]; ip, ix = T.indptr, T.indices
    cnt = np.diff(ip); par = np.full(n, -1)
    for j in range(n):
        r = ix[ip[j]:ip[j + 1]]; r = r[r > j]
        if r.size: par[j] = r[0]
    sn = np.zeros(n, np.int64)
    for j in range(1, n):
        sn[j] = sn[j - 1] if (par[j - 1] == j and cnt[j - 1] == cnt[j] + 1) else sn[j - 1] + 1
    extra = 0
    if leaf:
        size = np.ones(n, np.int64)
        for j in range(n):
            if par[j] >= 0: size[par[j]] += size[j]
        root_of = np.full(n, -1)
        for j in range(n - 1, -1, -1):                      # top-down: a column inherits its parent's block if the parent is in one
            if par[j] >= 0 and root_of[par[j]] >= 0: root_of[j] = root_of[par[j]]
            elif size[j] <= leaf: root_of[j] = j
        m = root_of >= 0; sn = np.where(m, n + root_of, sn)
        _, sn = np.unique(sn, return_inverse=True)
        bs = np.bincount(root_of[m]); bs = bs[bs > 0]; extra = int((bs * (bs + 1) // 2).sum())
    ns = int(sn.max()) + 1; lev = np.ones(ns, np.int64)
    for j in range(n):
        r = ix[ip[j]:ip[j + 1]]; t = sn[r[r > j]]; t = t[t != sn[j]]
        if t.size: np.maximum.at(lev, t, lev[sn[j]] + 1)
    return int(lev.max()), ns, extra

t00 = time.time()
nx = int(sys.argv[1]) if len(sys.argv) > 1 else 40; part = sys.argv[2] if len(sys.argv) > 2 else 'cells'
A, Plin, isG = build(nx, nx); n = A.shape[0]; A = sp.csr_matrix(A)
iG = np.where(isG)[0]; iL = np.where(~isG)[0]; nL, nG = len(iL), len(iG)
ALL = sp.csr_matrix(A[iL][:, iL]); AGL = sp.csr_matrix(A[iG][:, iL]); PGG = sp.csr_matrix(Plin[iG][:, iG])
b = np.random.default_rng(1).standard_normal(n); Aop = lambda v: A @ v; nnzA = A.nnz
stL = lu_stats(ALL, 'ND'); stG = lu_stats(PGG, 'ND')
pL, pG = stL['p'], stG['p']
assert (stL['lu'].perm_r == np.arange(nL)).all() and (stL['lu'].perm_c == np.arange(nL)).all()
LL = sp.csr_matrix(stL['lu'].L); UL = sp.csr_matrix(stL['lu'].U); LG = sp.csr_matrix(stG['lu'].L); UG = sp.csr_matrix(stG['lu'].U)
print(f'[{nx}x{nx}] n={n} cells-block {nL} rails {nG} nnz(A)={nnzA}; ND factors: cells F={stL["F"]:.2e} S={stL["S"]} crit.path={stL["depth_f"]} '
      f'levels L/U={stL["dL"]}/{stL["dU"]}; rails F={stG["F"]:.2e} S={stG["S"]} crit.path={stG["depth_f"]} levels L/U={stG["dL"]}/{stG["dU"]}  [{time.time()-t00:.1f} s]')

def exL(v): y = np.empty(nL); y[pL] = stL['lu'].solve(v[pL]); return y
def exG(v): y = np.empty(nG); y[pG] = stG['lu'].solve(v[pG]); return y
def tri_jac(L_, U_, k):
    """k Jacobi sweeps in place of each triangular solve of an LU pair (L unit lower)."""
    Ls = sp.csr_matrix(sp.tril(L_, -1)); du = U_.diagonal(); Us = sp.csr_matrix(sp.triu(U_, 1))
    def f(v):
        y = v.copy()
        for _ in range(k): y = v - Ls @ y
        z = y / du
        for _ in range(k): z = (y - Us @ z) / du
        return z
    return f
def mk(solL, solG, par=False):
    def Minv(v):
        y = np.empty(n); yL = solL(v[iL]); y[iL] = yL
        y[iG] = solG(v[iG] if par else v[iG] - AGL @ yL); return y
    return Minv
def report(name, solL, solG, dLs, dGs, setup_depth, work_apply, setup_work, par=False, note=''):
    i6, i10, res = fg(Aop, b, mk(solL, solG, par))
    per = (max(dLs, dGs) if par else dLs + 1 + dGs) + 1 + ORTHO
    f = lambda it: 'fail' if it is None else f'{it:3d}'
    tot = lambda it: '   -' if it is None else f'{setup_depth + it * per:5d}'
    wk = lambda it: '    -' if it is None else f'{(setup_work + it * (work_apply + nnzA)) / nnzA:6.1f}'
    print(f'  {name:54s} its {f(i6)}/{f(i10)}  depth/it {per:4d}  setup depth {setup_depth:4d}  depth per Newton {tot(i6)}/{tot(i10)}  '
          f'work/nnz(A) {wk(i6)}/{wk(i10)} {note}')
    return i6, i10

dLex, dGex = stL['dL'] + stL['dU'], stG['dL'] + stG['dU']
hLl, nsl, _ = snode_levels(stL['lu'].L); hLu, _, _ = snode_levels(sp.csc_matrix(stL['lu'].U.T))
hGl, nsg, _ = snode_levels(stG['lu'].L); hGu, _, _ = snode_levels(sp.csc_matrix(stG['lu'].U.T))
hLl2, _, exL2 = snode_levels(stL['lu'].L, leaf=32); hLu2, _, _ = snode_levels(sp.csc_matrix(stL['lu'].U.T), leaf=32)
hGl2, _, exG2 = snode_levels(stG['lu'].L, leaf=32); hGu2, _, _ = snode_levels(sp.csc_matrix(stG['lu'].U.T), leaf=32)
dLsi, dGsi = (2 * hLl - 1) + (2 * hLu - 1), (2 * hGl - 1) + (2 * hGu - 1)
dLsi2, dGsi2 = (2 * hLl2 - 1) + (2 * hLu2 - 1), (2 * hGl2 - 1) + (2 * hGu2 - 1)
print(f'  supernodal DAG height (fundamental supernodes): cells L/U {hLl}/{hLu} ({nsl} supernodes), rails L/U {hGl}/{hGu} ({nsg});'
      f' with bottom subtrees <= 32 columns as dense inverted blocks: cells {hLl2}/{hLu2} (+{exL2} stored entries, factor has {stL["S"]}),'
      f' rails {hGl2}/{hGu2} (+{exG2}, factor has {stG["S"]})')
print('  columns: outer its at 1e-6/1e-10 | depth per outer iteration | per-Newton setup depth | total depth per Newton | work in units of nnz(A)')
SL, SG, FL = stL['S'], stG['S'], stL['F']
report('B1 as specified: exact ND factors, level-scheduled', exL, exG, dLex, dGex, stL['depth_f'], SL + SG, FL)
report('same, inverted supernodes (exact up to rounding)', exL, exG, dLsi, dGsi, stL['depth_f'], SL + SG, FL)
report('same, + bottom subtrees <= 32 as dense blocks', exL, exG, dLsi2, dGsi2, stL['depth_f'], SL + SG + exL2 + exG2, FL)

if part == 'cells':
    print(' -- cell block replaced (rails exact, inverted supernodes) --')
    for k in (2, 4, 8):
        report(f'cells: {k} Jacobi sweeps per triangular solve', tri_jac(LL, UL, k), exG, 2 * k, dGsi2, stL['depth_f'], k * SL + SG, FL)
    t0 = time.time(); ML, s1, c1 = isai(LL, LL); MU, s2, c2 = isai(UL, UL)
    solL = lambda v: (lambda y: y)(MU @ (ML @ v[pL]))
    def isaiLU(v): y = np.empty(nL); y[pL] = MU @ (ML @ v[pL]); return y
    report(f'cells: ISAI of the exact L and U (pattern of L, U)', isaiLU, exG, 2, dGsi2, stL['depth_f'] + max(s1, s2), SL + SG, FL + c1 + c2,
           note=f'[max local system {max(s1, s2)}; build {time.time()-t0:.1f} s]')
    def isaiLU1(v):
        w = v[pL]; y = ML @ w; y = y + ML @ (w - LL @ y); z = MU @ y; z = z + MU @ (y - UL @ z); o = np.empty(nL); o[pL] = z; return o
    report(f'cells: ISAI of L and U + 1 correction sweep each', isaiLU1, exG, 6, dGsi2, stL['depth_f'] + max(s1, s2), 3 * SL + SG, FL + c1 + c2)
    for p in (1, 2, 3):
        t0 = time.time(); pat = powpat(ALL, p); M, smax, cub = isai(ALL, pat)
        report(f'cells: direct ISAI(A_LL^{p}), no factorisation', lambda v, M=M: M @ v, exG, 1, dGsi2, smax, M.nnz + SG, cub,
               note=f'[nnz(M)/nnz(A_LL) {M.nnz/ALL.nnz:.1f}; max local system {smax}; build {time.time()-t0:.1f} s]')
        if p == 2: Mkeep = M
    def isai_ref(v, M=Mkeep):
        y = M @ v; return y + M @ (v - ALL @ y)
    report('cells: direct ISAI(A_LL^2) + 1 correction sweep', isai_ref, exG, 3, dGsi2, 0, 2 * Mkeep.nnz + ALL.nnz + SG, 0)
    # cell-block Jacobi: 5 consecutive unknowns per cell (o, w1..w4) + the first gate node
    nb = (nL - 1) // 5; Ad = ALL.toarray() if nL < 9000 else None
    blocks = np.zeros((nb, 5, 5)); pos = np.full(nL, -1)
    for c in range(nb): blocks[c] = sub_dense(ALL, np.arange(5 * c, 5 * c + 5), pos)
    Binv = np.linalg.inv(blocks); dlast = ALL[nL - 1, nL - 1]
    def bj(v):
        y = np.empty(nL); y[:5 * nb] = np.einsum('bij,bj->bi', Binv, v[:5 * nb].reshape(nb, 5)).ravel(); y[-1] = v[-1] / dlast; return y
    for s in (1, 2, 3, 5):
        def bjs(v, s=s):
            y = bj(v)
            for _ in range(s - 1): y = y + bj(v - ALL @ y)
            return y
        report(f'cells: per-cell 5x5 explicit inverses, {s} sweep(s)', bjs, exG, 2 * s - 1, dGsi2, 5, s * 25 * nb + (s - 1) * ALL.nnz + SG, nb * 125)
    d = ALL.diagonal()
    for s in (2, 4, 8):
        def pj(v, s=s):
            y = v / d
            for _ in range(s - 1): y = y + (v - ALL @ y) / d
            return y
        report(f'cells: point Jacobi on A_LL, {s} sweeps', pj, exG, 2 * s - 1, dGsi2, 0, s * ALL.nnz + SG, 0)

if part in ('rails', 'combo'):
    ops = {}
    if part == 'rails': print(' -- rail block replaced (cells exact, inverted supernodes) --')
    def rep_r(name, sol, dG, work, **kw):
        ops[name] = (sol, dG, work)
        if part == 'rails': report('rails: ' + name, exL, sol, dLsi2, dG, stL['depth_f'], SL + work, FL, **kw)
    if part == 'rails':
        for k in (4, 16):
            rep_r(f'{k} Jacobi sweeps per triangular solve', (lambda f: (lambda v: (lambda y: y)(f(v))))(
                (lambda k: (lambda v: (lambda z: (lambda o: (o.__setitem__(pG, z), o)[1])(np.empty(nG)))(tri_jac(LG, UG, k)(v[pG]))))(k)), 2 * k, k * SG)
        for p in (1, 2, 4):
            Gf = fsai(PGG, p); GT = sp.csr_matrix(Gf.T)
            rep_r(f'FSAI on the lower pattern of P^{p} (G^T G)', lambda v, Gf=Gf, GT=GT: GT @ (Gf @ v), 2, 2 * Gf.nnz, note=f'[nnz(G)/nnz(P) {Gf.nnz/PGG.nnz:.1f}]')
    for r in ((2, 4, 6, 8) if part == 'rails' else (4, 6)):
        t0 = time.time(); M, smax, cub = isai(PGG, powpat(PGG, r))
        rep_r(f'ISAI(P^{r}): radius-{r} local inverse, built once', lambda v, M=M: M @ v, 1, M.nnz,
              note=f'[nnz(M)/nnz(P) {M.nnz/PGG.nnz:.1f}, {M.nnz/nG:.0f} per row; f32 gives the same count: see below; build {time.time()-t0:.1f} s]')
        if r == 4: M4 = M
        if r == 6: M6 = M
    M32 = M4.astype(np.float32)
    rep_r('ISAI(P^4) stored and applied in f32', lambda v: (M32 @ v.astype(np.float32)).astype(np.float64), 1, M4.nnz)
    rep_r('ISAI(P^4) + 1 correction sweep', lambda v: (lambda y: y + M4 @ (v - PGG @ y))(M4 @ v), 3, 2 * M4.nnz + PGG.nnz)
    for sm, nm, dsm in ((('jacobi', {'omega': 4.0 / 3.0}), 'weighted Jacobi', 1), (('chebyshev', {'degree': 2}), 'Chebyshev degree 2', 2)):
        ml = pyamg.smoothed_aggregation_solver(PGG, max_coarse=200, presmoother=sm, postsmoother=sm, coarse_solver='pinv')
        Lv = len(ml.levels); cc = ml.cycle_complexity()
        for nv in (1, 2):
            def vc(v, nv=nv, ml=ml):
                x = np.zeros_like(v)
                for _ in range(nv): x = ml.solve(v, x0=x, maxiter=1, cycle='V', tol=1e-30)
                return x
            rep_r(f'{nv} AMG V(1,1), {nm} smoother, dense coarse inverse', vc, nv * ((2 * dsm + 3) * (Lv - 1) + 1), nv * cc * PGG.nnz,
                  note=f'[{Lv} levels, cycle complexity {cc:.2f}]')
    if part == 'combo':
        print(' -- both blocks replaced --')
        nb = (nL - 1) // 5; blocks = np.zeros((nb, 5, 5)); pos = np.full(nL, -1)
        for c in range(nb): blocks[c] = sub_dense(ALL, np.arange(5 * c, 5 * c + 5), pos)
        Binv = np.linalg.inv(blocks); dlast = ALL[nL - 1, nL - 1]
        def bj(v):
            y = np.empty(nL); y[:5 * nb] = np.einsum('bij,bj->bi', Binv, v[:5 * nb].reshape(nb, 5)).ravel(); y[-1] = v[-1] / dlast; return y
        def bj2(v): y = bj(v); return y + bj(v - ALL @ y)
        Mc, smax, cub = isai(ALL, powpat(ALL, 2))
        cellops = {'per-cell 5x5 inverses, 1 sweep': (bj, 1, 5, 25 * nb, 125 * nb), 'per-cell 5x5 inverses, 2 sweeps': (bj2, 3, 5, 50 * nb + ALL.nnz, 125 * nb),
                   'ISAI(A_LL^2)': (lambda v: Mc @ v, 1, smax, Mc.nnz, cub)}
        for cn, (cs, cd, csd, cw, csw) in cellops.items():
            for rn in ('ISAI(P^4): radius-4 local inverse, built once', 'ISAI(P^6): radius-6 local inverse, built once', 'ISAI(P^4) stored and applied in f32',
                       '1 AMG V(1,1), weighted Jacobi smoother, dense coarse inverse'):
                rs, rd, rw = ops[rn]; short = rn.split(':')[0].split(',')[0]
                report(f'{cn} | {short}{" f32" if "f32" in rn else ""}', cs, rs, cd, rd, csd, cw + rw, csw)
                if 'P^4): ' in rn: report(f'{cn} | {short}, blocks in parallel', cs, rs, cd, rd, csd, cw + rw, csw, par=True)
print(f'[{time.time()-t00:.1f} s]')
