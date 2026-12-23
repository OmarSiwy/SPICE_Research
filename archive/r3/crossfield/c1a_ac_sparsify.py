"""C1a: Laplacian-paradigm preconditioners for B1's mesh block (rails.py family).
 - randomised approximate Cholesky (AC, Kyng-Sachdeva sampling in the Gao-Kyng-Spielman / rchol form) under random,
   dynamic min-degree and METIS nested-dissection orders;  split=2 is an AC2-like variant (two half-weight samples)
 - tree + off-tree-edge spectral sparsifier (feGRASS/pGRASS style: BFS tree from the pads, off-tree edges recovered by
   w * R_eff measured on the current sparsifier), factored exactly
 - references: exact factor (MMD, ND), AMG V-cycle with a Chebyshev (SpMV-only) smoother
Counts: nnz of the triangular factor, level-set depth of a triangular solve, PCG iterations on the mesh alone (1e-8),
outer flexible-GMRES iterations on the full matrix (1e-10) when the mesh solve is ONE application of the preconditioner.
Run: python3 -I c1a_ac_sparsify.py
"""
import sys, os, time, heapq
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla
import pymetis, pyamg
from rails import build
from x1b_fgmres import fgmres

def nd_perm(S):
    S = sp.csr_matrix(S); S = S + S.T; S.setdiag(0); S.eliminate_zeros()
    adj = [S.indices[S.indptr[i]:S.indptr[i+1]] for i in range(S.shape[0])]
    return np.asarray(pymetis.nested_dissection(adjacency=adj)[0])

def tri_depth(L):
    """level-set depth of a lower-triangular solve with csc L"""
    L = sp.csc_matrix(L); n = L.shape[0]; lev = np.ones(n, np.int32); ip, ix = L.indptr, L.indices
    for j in range(n):
        r = ix[ip[j]:ip[j+1]]; r = r[r > j]
        if r.size: np.maximum.at(lev, r, lev[j] + 1)
    return int(lev.max())

def ac_factor(P, order, rng, split=1):
    """approximate Cholesky of an SDDM matrix. order: permutation array or 'mindeg'. returns apply(r), nnzL, depth"""
    n = P.shape[0]; G = n
    adj = [dict() for _ in range(n + 1)]
    Pc = sp.triu(P, 1).tocoo()
    for i, j, v in zip(Pc.row, Pc.col, Pc.data):
        if v != 0.0: adj[i][j] = -v; adj[j][i] = -v
    exc = np.asarray(P.sum(axis=1)).ravel()
    for i in range(n):
        if exc[i] > 1e-13 * P[i, i]: adj[i][G] = exc[i]; adj[G][i] = exc[i]
    dyn = isinstance(order, str)
    if dyn: heap = [(len(adj[v]), rng.random(), v) for v in range(n)]; heapq.heapify(heap)
    done = np.zeros(n + 1, bool); pos = np.empty(n, np.int64); lev = np.ones(n + 1, np.int32)
    rows, cols, vals, D = [], [], [], np.empty(n)
    for step in range(n):
        if dyn:
            while True:
                dg, _, v = heapq.heappop(heap)
                if not done[v] and dg == len(adj[v]): break
        else: v = int(order[step])
        done[v] = True; pos[v] = step
        items = sorted(adj[v].items(), key=lambda t: t[1]); k = len(items)
        us = [u for u, _ in items]; ws = np.array([w for _, w in items]); d = ws.sum(); D[v] = d
        for u, w in items:
            del adj[u][v]
            if u != G: rows.append(u); cols.append(v); vals.append(-w / d); lev[u] = max(lev[u], lev[v] + 1)
        csum = np.cumsum(ws)
        for i in range(k - 1):
            S = d - csum[i]
            for _ in range(split):
                j = int(np.searchsorted(csum, csum[i] + rng.random() * S, side='right')); j = min(max(j, i + 1), k - 1)
                a, b = us[i], us[j]; wn = ws[i] * S / d / split
                adj[a][b] = adj[a].get(b, 0.0) + wn; adj[b][a] = adj[a][b]
        if dyn:
            for u in us:
                if u != G: heapq.heappush(heap, (len(adj[u]), rng.random(), u))
        adj[v] = None
    perm = np.argsort(pos)                                    # perm[step] = vertex
    L = sp.csc_matrix((vals, (pos[rows], pos[cols])), shape=(n, n)) + sp.identity(n, format='csc')
    lu = sla.splu(sp.csc_matrix(L), permc_spec='NATURAL', diag_pivot_thresh=0.0)
    def apply(r):
        y = lu.solve(r[perm]) / D[perm]; z = lu.solve(y, trans='T'); out = np.empty(n); out[perm] = z; return out
    return apply, L.nnz, int(lev[:n].max())

def pcg(P, b, Minv, rtol=1e-8, maxit=500):
    x = np.zeros_like(b); r = b.copy(); z = Minv(r); p = z.copy(); rz = r @ z; n0 = np.linalg.norm(b)
    for k in range(maxit):
        Ap = P @ p; a = rz / (p @ Ap); x += a * p; r -= a * Ap
        if np.linalg.norm(r) < rtol * n0: return x, k + 1
        z = Minv(r); rz2 = r @ z; p = z + (rz2 / rz) * p; rz = rz2
    return x, maxit

def exact(P, how):
    if how == 'ND':
        p = nd_perm(P); lu = sla.splu(sp.csc_matrix(P[p][:, p]), permc_spec='NATURAL', diag_pivot_thresh=0.0)
        def apply(r): out = np.empty_like(r); out[p] = lu.solve(r[p]); return out
    else:
        lu = sla.splu(sp.csc_matrix(P), permc_spec=how, diag_pivot_thresh=0.0); apply = lu.solve
    return apply, lu.L.nnz, tri_depth(lu.L)

def sparsifier(P1, nxy, frac, rounds=4):
    """P1: SDDM of ONE rail (n = nx*ny). BFS tree from the pad nodes + frac*n off-tree edges by w*R_eff, in rounds."""
    n = P1.shape[0]; U = sp.triu(P1, 1).tocoo(); E = list(zip(U.row, U.col)); W = -U.data
    exc = np.asarray(P1.sum(axis=1)).ravel(); pads = np.where(exc > 1.0)[0]
    A = sp.csr_matrix((np.ones(len(E)), (U.row, U.col)), shape=(n, n)); A = A + A.T
    par = -np.ones(n, int); seen = np.zeros(n, bool); seen[pads] = True; fr = list(pads)
    while fr:
        nf = []
        for u in fr:
            for v in A.indices[A.indptr[u]:A.indptr[u+1]]:
                if not seen[v]: seen[v] = True; par[v] = u; nf.append(v)
        fr = nf
    intree = np.array([(par[a] == b) or (par[b] == a) for a, b in E]); keep = intree.copy()
    def lap(mask):
        r = U.row[mask]; c = U.col[mask]; w = W[mask]
        Lm = sp.csr_matrix((np.r_[-w, -w], (np.r_[r, c], np.r_[c, r])), shape=(n, n))
        return Lm + sp.diags(np.asarray(-Lm.sum(axis=1)).ravel() + exc)
    k = int(frac * n)
    for rd in range(rounds if k else 0):
        Z = np.linalg.inv(lap(keep).toarray()); s = W * (Z[U.row, U.row] + Z[U.col, U.col] - 2 * Z[U.row, U.col]); s[keep] = -1
        keep[np.argsort(-s)[:k // rounds]] = True
    return lap(keep), int(keep.sum()), len(E)

def study(nx, full=True, heavy=True):
    t0 = time.time(); alpha = 2e11; A, Plin, isG = build(nx, nx, alpha=alpha); n = A.shape[0]
    iG = np.where(isG)[0]; iL = np.where(~isG)[0]; P = sp.csr_matrix(Plin[iG][:, iG]); nG = len(iG); nnzP = P.nnz; trilP = (nnzP + nG) // 2
    print(f'\n=== {nx}x{nx}: n={n}, mesh nodes {nG}, nnz(A)={A.nnz}, nnz(P_GG)={nnzP} (one triangle {trilP}) ===')
    rng = np.random.default_rng(7); bm = rng.standard_normal(nG)
    if full:
        ALL = A[iL][:, iL].tocsc(); AGL = A[iG][:, iL].tocsr(); luL = sla.splu(ALL, permc_spec='MMD_AT_PLUS_A', diag_pivot_thresh=0.0); SL = luL.L.nnz + luL.U.nnz
        b = np.random.default_rng(1).standard_normal(n); Aop = lambda v: A @ v
        print(f'    cell block: nnz(LU)={SL}, solve depth L {tri_depth(luL.L)} + U {tri_depth(luL.U.T)} (MMD order)')
    def outer(apply):
        if not full: return -1
        def Minv(v):
            y = np.empty(n); yL = luL.solve(v[iL]); y[iL] = yL; y[iG] = apply(v[iG] - AGL @ yL); return y
        return fgmres(Aop, b, Minv)[1]
    print(f'    {"mesh preconditioner":46s} {"nnz(L)/tril(P)":>14s} {"solve depth":>11s} {"PCG its":>8s} {"outer its":>9s} {"mesh depth/Newton":>18s} {"mesh work/nnz(P)":>17s}')
    def row(name, apply, nnzL, depth, steps_per_apply=None, work_per_apply=None):
        k = pcg(P, bm, apply)[1]; g = outer(apply)
        dpa = 2 * depth if steps_per_apply is None else steps_per_apply; wpa = (2 * nnzL) if work_per_apply is None else work_per_apply
        print(f'    {name:46s} {nnzL / trilP:14.2f} {depth:11d} {k:8d} {g:9d} {(g * dpa if g > 0 else -1):18d} {(g * wpa / nnzP if g > 0 else -1):17.1f}')
        return k, g
    for how in ('MMD_AT_PLUS_A', 'ND'): row(f'exact Cholesky, {how}', *exact(P, how))
    ndp = nd_perm(P)
    for nm, od in (('random', None), ('dynamic min-degree', 'mindeg'), ('nested dissection', ndp)):
        res = []
        for s in range(3):
            r2 = np.random.default_rng(100 + s); o = r2.permutation(nG) if od is None else od
            ap, nl, dp = ac_factor(P, o, r2); res.append((nl, dp) + tuple(pcg(P, bm, ap)[1:]) + (outer(ap),))
        res = np.array(res); g = res[:, 3]
        print(f'    {"AC, " + nm + " (3 seeds: min..max)":46s} {res[:,0].mean() / trilP:14.2f} {int(res[:,1].min()):5d}..{int(res[:,1].max()):<4d} {int(res[:,2].min()):3d}..{int(res[:,2].max()):<3d} {int(g.min()):4d}..{int(g.max()):<3d} {int((g * 2 * res[:,1]).mean()):18d} {(g * 2 * res[:,0]).mean() / nnzP:17.1f}')
    if heavy:
        r2 = np.random.default_rng(5); row('AC split=2 (AC2-like), dynamic min-degree', *ac_factor(P, 'mindeg', r2, split=2))
        r2 = np.random.default_rng(5); row('AC split=4, dynamic min-degree', *ac_factor(P, 'mindeg', r2, split=4))
        ml = pyamg.smoothed_aggregation_solver(P, max_coarse=50, presmoother=('chebyshev', {'degree': 3}), postsmoother=('chebyshev', {'degree': 3}))
        cc = ml.cycle_complexity(); nlv = len(ml.levels)
        def vc(v): return ml.solve(v, x0=np.zeros_like(v), maxiter=1, cycle='V', tol=1e-30)
        row(f'AMG V-cycle, Chebyshev-3 smoother ({nlv} levels)', vc, 0, 0, steps_per_apply=nlv * 10, work_per_apply=cc * nnzP)
        P1 = sp.csr_matrix(P[:nG // 2][:, :nG // 2]) if False else None
        # one rail = every second mesh index (r nodes); extract it via its connected component
        ncomp, lab = sp.csgraph.connected_components(P); i1 = np.where(lab == 0)[0]; i2 = np.where(lab == 1)[0]; P1 = sp.csr_matrix(P[i1][:, i1])
        for frac in (0.0, 0.1, 0.3):
            S1, ke, ne = sparsifier(P1, nx, frac)
            Sfull = sp.lil_matrix((nG, nG)); S1c = S1.tocoo(); Sfull[i1[S1c.row], i1[S1c.col]] = S1c.data; Sfull[i2[S1c.row], i2[S1c.col]] = S1c.data
            ap, nl, dp = exact(sp.csc_matrix(Sfull), 'MMD_AT_PLUS_A'); row(f'sparsifier tree+{frac:.0%}|V| ({ke}/{ne} edges), exact', ap, nl, dp)
    print(f'    [{time.time() - t0:.1f} s]')

study(40)
study(70, heavy=False)
# depth scaling of AC on the mesh alone
print('\n=== depth scaling, mesh alone (one rail pair): exact ND vs AC ===')
for nx in (40, 70, 100):
    A, Plin, isG = build(nx, nx, alpha=2e11); iG = np.where(isG)[0]; P = sp.csr_matrix(Plin[iG][:, iG]); nG = len(iG)
    _, nlE, dE = exact(P, 'ND'); out = [f'{nx}x{nx} (mesh n={nG}): exact ND nnzL {nlE} depth {dE}']
    for nm, od in (('random', None), ('mindeg', 'mindeg')):
        r2 = np.random.default_rng(3); ap, nl, dp = ac_factor(P, r2.permutation(nG) if od is None else od, r2)
        k = pcg(P, np.random.default_rng(7).standard_normal(nG), ap)[1]; out.append(f'AC {nm}: nnzL {nl} depth {dp} PCG {k}')
    print('   ' + ' | '.join(out))
