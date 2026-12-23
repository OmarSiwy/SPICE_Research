"""F3: depth of the DIRECT path and of tearing, in dependent steps.
 (1) full matrix under nested dissection: pivot-chain critical path, level-schedule depth of the solves, height of the supernodal
     DAG (solve depth with inverted diagonal blocks = 2*height - 1 per triangle), with and without dense bottom blocks;
 (2) Newton-Schulz inversion of the root front (top separator Schur complement): iterations cold, and warm-started from the
     inverse at the previous linearisation point; extra arithmetic = (4*its - 2/3) * sum k^3 over supernodes;
 (3) nested-dissection depth against n on 2D and 3D grids;
 (4) one-level tearing (bordered block diagonal, k blocks) and the Schur complement onto device ports, as counts.
Run: python3 -I f3_direct_depth.py <nx> <nd|ns|grids|tear>
"""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(1, '/home/claude/work/experiments2')
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla
import pymetis
from rails import build
from common import lu_stats, nd_perm
import functools
print = functools.partial(print, flush=True)

def snodes(T):
    T = sp.csc_matrix(T); T.sort_indices(); n = T.shape[0]; ip, ix = T.indptr, T.indices
    cnt = np.diff(ip); par = np.full(n, -1)
    for j in range(n):
        r = ix[ip[j]:ip[j + 1]]; r = r[r > j]
        if r.size: par[j] = r[0]
    sn = np.zeros(n, np.int64)
    for j in range(1, n):
        sn[j] = sn[j - 1] if (par[j - 1] == j and cnt[j - 1] == cnt[j] + 1) else sn[j - 1] + 1
    return T, par, sn

def height(T, par, sn, leaf=0):
    n = T.shape[0]; ip, ix = T.indptr, T.indices; extra = 0; sn = sn.copy()
    if leaf:
        size = np.ones(n, np.int64)
        for j in range(n):
            if par[j] >= 0: size[par[j]] += size[j]
        root_of = np.full(n, -1)
        for j in range(n - 1, -1, -1):
            if par[j] >= 0 and root_of[par[j]] >= 0: root_of[j] = root_of[par[j]]
            elif size[j] <= leaf: root_of[j] = j
        m = root_of >= 0; sn = np.where(m, n + root_of, sn); _, sn = np.unique(sn, return_inverse=True)
        bs = np.bincount(root_of[m]); bs = bs[bs > 0]; extra = int((bs * (bs + 1) // 2).sum())
    ns = int(sn.max()) + 1; lev = np.ones(ns, np.int64)
    for j in range(n):
        r = ix[ip[j]:ip[j + 1]]; t = sn[r[r > j]]; t = t[t != sn[j]]
        if t.size: np.maximum.at(lev, t, lev[sn[j]] + 1)
    k = np.bincount(sn).astype(float)
    return int(lev.max()), ns, extra, float((k ** 3).sum()), int(k.max())

def nd_report(A, label):
    st = lu_stats(A, 'ND'); L = st['lu'].L
    T, par, sn = snodes(L); Tu, paru, snu = snodes(sp.csc_matrix(st['lu'].U.T))
    out = {}
    for leaf in (0, 32, 64):
        h, ns, ex, k3, kmax = height(T, par, sn, leaf); hu, _, _, _, _ = height(Tu, paru, snu, leaf)
        out[leaf] = (max(h, hu), ex, k3, kmax)
    n = A.shape[0]
    print(f'  {label:22s} n={n:6d} nnz(L+U)={st["S"]:9d} F={st["F"]:.3e} pivot-chain crit.path={st["depth_f"]:4d} solve levels L+U={st["dL"]+st["dU"]:5d} | '
          f'supernodal height {out[0][0]:3d} (solve 2 triangles: {2*(2*out[0][0]-1):4d}) | leaf<=32: {out[32][0]:3d} ({2*(2*out[32][0]-1):4d}, +{out[32][1]/st["S"]:.2f}x entries) | '
          f'leaf<=64: {out[64][0]:3d} ({2*(2*out[64][0]-1):4d}, +{out[64][1]/st["S"]:.2f}x) | widest front {out[0][3]} | sum k^3 = {out[0][2]:.2e} ({out[0][2]/st["F"]:.2f} F)')
    return st, out

def newton_schulz(S, X0, tols=(1e-3, 1e-12), maxit=200):
    k = S.shape[0]; X = X0.copy(); I = np.eye(k); res = []; hit = {}
    r0 = np.linalg.norm(I - S @ X, 2)
    for it in range(maxit + 1):
        Rm = I - S @ X; r = np.linalg.norm(Rm) / np.sqrt(k)
        for t in tols:
            if t not in hit and r < t: hit[t] = it
        if len(hit) == len(tols) or not np.isfinite(r) or r > 1e6: break
        X = X + X @ Rm
    return r0, [hit.get(t) for t in tols]

t00 = time.time(); nx = int(sys.argv[1]) if len(sys.argv) > 1 else 40; part = sys.argv[2] if len(sys.argv) > 2 else 'nd'
if part == 'nd':
    A, Plin, isG = build(nx, nx); iG = np.where(isG)[0]; iL = np.where(~isG)[0]
    print(f'[rails {nx}x{nx}] direct path under METIS nested dissection')
    nd_report(A, 'full matrix'); nd_report(sp.csc_matrix(A[iL][:, iL]), 'cell block A_LL'); nd_report(sp.csc_matrix(Plin[iG][:, iG]), 'rail block P_GG')

if part == 'ns':
    A, _, _ = build(nx, nx); A = sp.csc_matrix(A); n = A.shape[0]; p = nd_perm(A)
    def root_front(M):
        lu = sla.splu(sp.csc_matrix(M[p][:, p]), permc_spec='NATURAL', diag_pivot_thresh=0.0)
        return lu
    lu = root_front(A); T, par, sn = snodes(lu.L); k = int((sn == sn[-1]).sum())
    front = lambda lu: (lu.L[n - k:, n - k:] @ lu.U[n - k:, n - k:]).toarray()
    S1 = front(lu); X1 = np.linalg.inv(S1)
    print(f'[rails {nx}x{nx}] root front (top separator Schur complement): k = {k}, cond_2 = {np.linalg.cond(S1):.2e}, symmetric to {np.abs(S1-S1.T).max()/np.abs(S1).max():.1e}')
    cold = S1.T / (np.linalg.norm(S1, 1) * np.linalg.norm(S1, np.inf)); r0, its = newton_schulz(S1, cold)
    print(f'  cold start X0 = S^T/(|S|_1 |S|_inf): |I - S X0|_2 = {r0:.6f}; iterations to 1e-3 / 1e-12: {its[0]} / {its[1]}   (pivot chain: {k} steps)')
    d = np.diag(1 / np.diag(S1)); r0, its = newton_schulz(S1, d)
    print(f'  cold start X0 = diag(S)^-1         : |I - S X0|_2 = {r0:.6f}; iterations to 1e-3 / 1e-12: {its[0]} / {its[1]}')
    print('  warm start X0 = inverse of the root front at the previous linearisation point:')
    cases = [('all device conductances x 1.001', dict(dev_scale=1.001)), ('all device conductances x 1.01', dict(dev_scale=1.01)),
             ('all device conductances x 1.1', dict(dev_scale=1.1)), ('all device conductances x 2', dict(dev_scale=2.0)),
             ('5% of cells change region (f_sw 0.15 -> 0.20)', dict(f_sw=0.20)), ('15% of cells change region (f_sw -> 0.30)', dict(f_sw=0.30)),
             ('every cell re-drawn (new seed; coupling caps move too)', dict(seed=1)),
             ('step size x 2 (alpha 2e11 -> 1e11)', dict(alpha=1e11)), ('step size x 10 (alpha -> 2e10)', dict(alpha=2e10))]
    for name, kw in cases:
        A2, _, _ = build(nx, nx, **kw); S2 = front(root_front(sp.csc_matrix(A2)))
        r0, its = newton_schulz(S2, X1)
        rel = np.linalg.norm(S2 - S1, 2) / np.linalg.norm(S1, 2)
        print(f'    {name:56s}: |dS|/|S| = {rel:.1e}, |I - S\' X0|_2 = {r0:.2e}, iterations to 1e-3 / 1e-12: {its[0]} / {its[1]}')

if part == 'grids':
    print('[nested dissection depth against n; grid Laplacians + 1e-3 on the diagonal]')
    def lap(dims):
        mats = [sp.diags([-1, 2, -1], [-1, 0, 1], shape=(d, d)) for d in dims]; n = int(np.prod(dims)); Aall = sp.csr_matrix((n, n))
        for i, M in enumerate(mats):
            ops = [sp.identity(d) for d in dims]; ops[i] = M; K = ops[0]
            for o in ops[1:]: K = sp.kron(K, o)
            Aall = Aall + K
        return sp.csc_matrix(Aall + 1e-3 * sp.identity(n))
    rows = {}
    for tag, sizes in (('2D', (32, 64, 128)), ('3D', (10, 14, 20))):
        for k in sizes:
            dims = (k, k) if tag == '2D' else (k, k, k)
            st, out = nd_report(lap(dims), f'{tag} {k}^{len(dims)}'); rows.setdefault(tag, []).append((st['S'] and int(np.prod(dims)), st['depth_f'], out[0][0], out[32][0], st['F']))
    for tag, r in rows.items():
        (n0, d0, h0, hl0, F0), (n1, d1, h1, hl1, F1) = r[0], r[-1]; e = lambda a, b: np.log(b / a) / np.log(n1 / n0)
        print(f'  {tag}: exponents in n between the smallest and largest grid: pivot-chain depth n^{e(d0, d1):.2f}, supernodal height n^{e(h0, h1):.2f} '
              f'(+{(h1 - h0) / np.log2(n1 / n0):.1f} per doubling of n), F n^{e(F0, F1):.2f}')

if part == 'tear':
    A, Plin, isG = build(nx, nx); A = sp.csc_matrix(A); n = A.shape[0]
    base = lu_stats(A, 'ND'); print(f'[rails {nx}x{nx}] tearing as a formulation choice. Reference: nested dissection F={base["F"]:.3e}, crit.path={base["depth_f"]}')
    S = sp.csr_matrix(abs(A) + abs(A.T)); S.setdiag(0); S.eliminate_zeros(); adj = [S.indices[S.indptr[i]:S.indptr[i + 1]] for i in range(n)]
    for kparts in (16, 64, 256):
        _, mem = pymetis.part_graph(kparts, adjacency=adj); mem = np.asarray(mem)
        C = S.tocoo(); cut = mem[C.row] != mem[C.col]; cr, cc = C.row[cut], C.col[cut]
        deg = np.bincount(np.concatenate([cr, cc]), minlength=n); border = np.zeros(n, bool)
        for u, v in sorted(zip(cr, cc), key=lambda e: -max(deg[e[0]], deg[e[1]])):
            if not border[u] and not border[v]: border[u if deg[u] >= deg[v] else v] = True
        interior = np.where(~border)[0]; m = int(border.sum())
        AI = sp.csc_matrix(A[interior][:, interior]); sti = lu_stats(AI, 'MMD')
        sizes = np.bincount(mem[interior], minlength=kparts)
        Fb = 2 / 3 * m ** 3
        print(f'  BBD, {kparts:3d} blocks: border m = {m:5d} ({m/n:.1%} of n), largest block {sizes.max()}; interior F = {sti["F"]:.2e} (crit.path {sti["depth_f"]}), '
              f'dense border (2/3)m^3 = {Fb:.2e}; total / ND = {(sti["F"] + Fb) / base["F"]:6.1f}x; depth with pivot chains {sti["depth_f"] + m}; '
              f'border as an explicit dense inverse: {m*m*8/1e6:.0f} MB per apply in f64')
    # Schur complement onto device ports: eliminate the linear-only interior wire nodes (w1..w3 of every cell) once
    per = 7; nc = nx * nx; I = np.array([c * per + 3 + k for c in range(nc) for k in range(3)]); mask = np.ones(n, bool); mask[I] = False; B = np.where(mask)[0]
    AII = sp.csc_matrix(A[I][:, I]); AIB = sp.csc_matrix(A[I][:, B]); ABI = sp.csc_matrix(A[B][:, I]); ABB = sp.csc_matrix(A[B][:, B])
    stI = lu_stats(AII, 'MMD'); X = sla.spsolve(AII, AIB); Sc = sp.csc_matrix(ABB - ABI @ X); Sc.data[np.abs(Sc.data) < 1e-300] = 0; Sc.eliminate_zeros()
    stS = lu_stats(Sc, 'ND')
    print(f'  Schur complement onto device ports (eliminate {len(I)} linear-only wire nodes once): n {n} -> {len(B)}, nnz {A.nnz} -> {Sc.nnz}; '
          f'per-iteration F = {stS["F"]:.3e} ({stS["F"]/base["F"]:.2f} of the full ND factor), crit.path {stS["depth_f"]} (full: {base["depth_f"]}); one-off F = {stI["F"]:.2e}')
print(f'[{time.time()-t00:.1f} s]')
