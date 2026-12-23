#!/usr/bin/env python3
"""y1_hier.py <case> [ntop]  -- rank structure of REAL fronts (lead 1: HODLR / HSS / BLR).

case: RAM128 | housekeeping | digital_pll   full MNA matrix A = G + (2/h) C at h = 10 ps (round-3 caches, read only)
      <design>:mesh      the supply-mesh block P_GG of that design
      <design>:nomesh    A with the mesh rows and columns removed (transistors + signal RC + coupling)
      grid2d:N | grid3d:N   controls (5-point N x N, 7-point N^3, random conductances)
Method: METIS nested dissection, one SuperLU factorisation with diagonal pivots, fundamental supernodes read from L.
The fully summed pivot block of a supernode [a,b) is F11 = L[a:b,a:b] U[a:b,a:b]  (the front before its own elimination).
Each F11 is scaled to unit diagonal, clustered by recursive METIS bisection of its own 10-nearest-neighbour graph in |F11|
(a clustering that sees the numbers: favourable to the low-rank formats), then:
  HODLR  : rank of every off-diagonal block of the binary tree, bytes / w^2
  HSS    : rank of the whole block row / column of each cluster (bounds any nested-basis format)
  BLR    : flat partitions with blocks <= 64 / 128 / 256, bytes / w^2; flop model from the ranks of the blocks of L and U
  use    : S~ = front with every HODLR block truncated; one solve with S~ (residual), GMRES(S, S~^-1) iterations to 1e-10
All thresholds are absolute: eps * ||F11_scaled||_2.  Counts only; nothing is timed for speed.
"""
import sys, os, time, pickle, resource
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla, scipy.linalg as la
import pymetis
from lib import A_of, surrogate, nd_perm, fgmres, its_to

EPS = (1e-2, 1e-4, 1e-8, 1e-12); LEAF = 64
CACHE = '/home/claude/work/r3/netlists/cache_%s.pkl'


def load(case):
    name, _, var = case.partition(':')
    if name == 'grid2d' or name == 'grid3d':
        N = int(var); rng = np.random.default_rng(0)
        dims = (N, N) if name == 'grid2d' else (N, N, N); n = int(np.prod(dims)); idx = np.arange(n).reshape(dims)
        ii, jj = [], []
        for ax in range(len(dims)):
            a = np.take(idx, np.arange(dims[ax] - 1), axis=ax).ravel(); b = np.take(idx, np.arange(1, dims[ax]), axis=ax).ravel()
            ii.append(a); jj.append(b)
        i = np.concatenate(ii); j = np.concatenate(jj); g = rng.uniform(0.5, 2.0, i.size)
        A = sp.coo_matrix((np.concatenate([g, g, -g, -g]), (np.concatenate([i, j, i, j]), np.concatenate([i, j, j, i]))), shape=(n, n)).tocsc()
        return (A + 1e-3 * sp.eye(n)).tocsc(), None
    M = pickle.load(open(CACHE % name, 'rb')); A = A_of(M, 2e11); kind = M['kind']; isG = M['isG']
    if var == 'mesh':
        iG = np.where(isG)[0]; return (M['Glin'] + 2e11 * (M['Cgnd'] + M['Ccc']))[iG][:, iG].tocsc(), kind[iG]
    if var == 'nomesh':
        iL = np.where(~isG)[0]; return A[iL][:, iL].tocsc(), kind[iL]
    return A, kind


def cluster(S):
    w = S.shape[0]; W = np.abs(S) + np.abs(S.T); np.fill_diagonal(W, 0.0); k = min(10, w - 1)
    idx = np.argpartition(-W, k, axis=1)[:, :k]; rows = np.repeat(np.arange(w), k); cols = idx.ravel(); ok = W[rows, cols] > 0
    G = sp.coo_matrix((np.ones(int(ok.sum())), (rows[ok], cols[ok])), shape=(w, w)); G = ((G + G.T) > 0).astype(np.int8).tocsr()
    order = []; nodes = []; leaves = []

    def rec(ids, lev):
        s = len(order)
        if len(ids) <= LEAF:
            order.extend(ids.tolist()); leaves.append((s, s + len(ids))); return
        sub = G[ids][:, ids].tocsr(); m = len(ids)
        adj = [sub.indices[sub.indptr[i]:sub.indptr[i + 1]] for i in range(m)]
        try:
            _, part = pymetis.part_graph(2, adjacency=adj); part = np.asarray(part)
        except Exception:
            part = (np.arange(m) >= m // 2).astype(int)
        if part.sum() < m // 8 or part.sum() > m - m // 8: part = (np.arange(m) >= m // 2).astype(int)
        rec(ids[part == 0], lev + 1); mid = len(order); rec(ids[part == 1], lev + 1)
        nodes.append((lev, s, mid, len(order)))
    rec(np.arange(w), 0)
    return np.array(order), nodes, leaves


def partition(nodes, w, b):
    mids = {(s, e): m for _, s, m, e in nodes}; out = []; stack = [(0, w)]
    while stack:
        s, e = stack.pop()
        if e - s > b and (s, e) in mids: m = mids[(s, e)]; stack += [(m, e), (s, m)]
        else: out.append((s, e))
    return sorted(out)


def lu_nopiv(A, nb=64):
    A = A.copy(); n = A.shape[0]
    for k in range(0, n, nb):
        e = min(k + nb, n)
        for j in range(k, e):
            A[j + 1:e, j] /= A[j, j]; A[j + 1:e, j + 1:e] -= np.outer(A[j + 1:e, j], A[j, j + 1:e])
        if e < n:
            L11 = np.tril(A[k:e, k:e], -1) + np.eye(e - k); U11 = np.triu(A[k:e, k:e])
            A[k:e, e:] = la.solve_triangular(L11, A[k:e, e:], lower=True, unit_diagonal=True)
            A[e:, k:e] = la.solve_triangular(U11.T, A[e:, k:e].T, lower=True).T
            A[e:, e:] -= A[e:, k:e] @ A[k:e, e:]
    return np.tril(A, -1) + np.eye(n), np.triu(A)


def cnt(sv, thr): return [int((sv > t).sum()) for t in thr]


def blr(S, Lf, Uf, parts, thr):
    p = len(parts); b = np.array([e - s for s, e in parts], float); nq = len(thr)
    by = np.zeros(nq); rL = np.zeros((nq, p, p)); rU = np.zeros((nq, p, p))
    for i, (s0, e0) in enumerate(parts):
        for j, (s1, e1) in enumerate(parts):
            if i == j: by += b[i] ** 2; continue
            r = np.array(cnt(la.svdvals(S[s0:e0, s1:e1]), thr)); by += np.minimum(r * (b[i] + b[j]), b[i] * b[j])
            if i > j: rL[:, i, j] = cnt(la.svdvals(Lf[s0:e0, s1:e1]), thr)
            else: rU[:, i, j] = cnt(la.svdvals(Uf[s0:e0, s1:e1]), thr)
    w = b.sum(); fl = np.zeros(nq)
    for q in range(nq):
        f = 0.0
        for k in range(p):
            f += 2 / 3 * b[k] ** 3
            r1 = rL[q, k + 1:, k]; r2 = rU[q, k, k + 1:]; bi = b[k + 1:]
            f += ((r1 + r2) * b[k] ** 2).sum() + (4 * bi * b[k] * (r1 + r2)).sum()          # panel solves + compression
            R1, R2 = np.meshgrid(r1, r2, indexing='ij'); Bi, Bj = np.meshgrid(bi, bi, indexing='ij'); mn = np.minimum(R1, R2)
            f += np.minimum(2 * Bi * Bj * b[k], 2 * R1 * R2 * b[k] + 2 * Bi * R1 * R2 + 2 * mn * Bi * Bj).sum()
        fl[q] = f / (2 / 3 * w ** 3)
    return by / w ** 2, fl, p


def analyse(tag, F11, comp, share):
    w = F11.shape[0]; d = 1 / np.sqrt(np.abs(np.diag(F11)) + 1e-300); S = F11 * d[:, None] * d[None, :]
    order, nodes, leaves = cluster(S); S = np.ascontiguousarray(S[np.ix_(order, order)])
    sv = la.svdvals(S); nrm = sv[0]; thr = [e * nrm for e in EPS]; nq = len(EPS)
    print(f'\n== {tag}: w={w}  pivot-block share of all factor flops {share:.3f}  kinds(wire/devterm/cell/mesh)={comp}  cond2={sv[0]/sv[-1]:.1e}  '
          f'asym={np.linalg.norm(S-S.T)/np.linalg.norm(S):.2f}  tree depth {max(l for l, *_ in nodes)+1}, leaves {len(leaves)}')
    St = [S.copy() for _ in EPS]; hod = np.zeros(nq); nlev = max(l for l, *_ in nodes) + 1
    lev_sz = np.zeros(nlev, int); lev_r = np.zeros((nlev, nq), int); hss_r = np.zeros((nlev, nq), int)
    for lev, s, m, e in nodes:
        lev_sz[lev] = max(lev_sz[lev], (e - s) // 2)
        for r0, r1, c0, c1 in ((s, m, m, e), (m, e, s, m)):
            U_, s_, Vt = la.svd(S[r0:r1, c0:c1], full_matrices=False); rr = cnt(s_, thr)
            for q in range(nq):
                r = rr[q]; lev_r[lev, q] = max(lev_r[lev, q], r); hod[q] += min(r * (r1 - r0 + c1 - c0), (r1 - r0) * (c1 - c0))
                St[q][r0:r1, c0:c1] = (U_[:, :r] * s_[:r]) @ Vt[:r]
        if lev <= 3:                                               # HSS block rows / columns of the two children
            for a, b_ in ((s, m), (m, e)):
                msk = np.ones(w, bool); msk[a:b_] = False
                rr = np.maximum(cnt(la.svdvals(S[msk][:, a:b_]), thr), cnt(la.svdvals(S[a:b_][:, msk]), thr))
                hss_r[lev] = np.maximum(hss_r[lev], rr)
    hod += sum((e - s) ** 2 for s, e in leaves); hod /= w * w
    Lf, Uf = lu_nopiv(S); luerr = np.linalg.norm(Lf @ Uf - S) / np.linalg.norm(S)
    print('   eps                     ' + ''.join(f'{e:>12.0e}' for e in EPS))
    for lev in range(min(nlev, 5)):
        print(f'   HODLR max rank, level {lev} (block ~{lev_sz[lev]:4d})' + ''.join(f'{r:9d}' for r in lev_r[lev]) +
              (f'   | HSS block-row/col rank: {hss_r[lev].tolist()}' if lev <= 3 else ''))
    print(f'   HODLR bytes / w^2        ' + ''.join(f'{v:12.3f}' for v in hod))
    for b in (64, 128, 256):
        parts = partition(nodes, w, b)
        if len(parts) < 3: continue
        by, fl, p = blr(S, Lf, Uf, parts, thr)
        print(f'   BLR b<={b:3d} (p={p:2d}) bytes   ' + ''.join(f'{v:12.3f}' for v in by))
        print(f'   BLR b<={b:3d} flop model      ' + ''.join(f'{v:12.3f}' for v in fl))
    rng = np.random.default_rng(3); bvec = rng.standard_normal(w); res = []; its = []
    for q in range(nq):
        lu = la.lu_factor(St[q]); x = la.lu_solve(lu, bvec); res.append(np.linalg.norm(bvec - S @ x) / np.linalg.norm(bvec))
        _, g, _, h = fgmres(lambda v: S @ v, bvec, lambda v: la.lu_solve(lu, v), rtol=1e-10, m=60); its.append(g if h[-1] < 1e-10 else 999)
    print(f'   one solve with HODLR S~: residual ' + ''.join(f'{v:11.1e} ' for v in res))
    print(f'   GMRES(S, S~^-1) its to 1e-10      ' + ''.join(f'{v:11d} ' for v in its) + f'   (no-pivot LU check {luerr:.1e})')
    return w, hod, lev_r[0], lev_sz[0]


def front_model(L, U, Ud, a, b, thr_eps):
    """BLR flop model of one whole front (pivot block + borders) from measured block ranks. Returns dense flops, ratio per eps, mean relative border rank."""
    w = b - a; Lc = L[:, a:b].tocoo(); Ur = U[a:b, :].tocoo()
    m1 = Lc.row < b; L11 = np.zeros((w, w)); L11[Lc.row[m1] - a, Lc.col[m1]] = Lc.data[m1]
    rows = np.unique(Lc.row[~m1]); m = rows.size; L21 = np.zeros((m, w)); L21[np.searchsorted(rows, Lc.row[~m1]), Lc.col[~m1]] = Lc.data[~m1]
    m2 = Ur.col < b; U11 = np.zeros((w, w)); U11[Ur.row[m2], Ur.col[m2] - a] = Ur.data[m2]
    cols = np.unique(Ur.col[~m2]); mc = cols.size; U12 = np.zeros((w, mc)); U12[Ur.row[~m2], np.searchsorted(cols, Ur.col[~m2])] = Ur.data[~m2]
    sp_ = 1 / np.sqrt(np.abs(Ud[a:b])); F11 = sp_[:, None] * (L11 @ U11) * sp_[None, :]
    F21 = (1 / np.sqrt(np.abs(Ud[rows])))[:, None] * (L21 @ U11) * sp_[None, :]; F12 = sp_[:, None] * (L11 @ U12) * (1 / np.sqrt(np.abs(Ud[cols])))[None, :]
    nq = len(thr_eps); dense = 2 / 3 * w ** 3 + w * w * (m + mc) + 2 * w * m * mc
    if w > LEAF:
        order, nodes, leaves = cluster(F11); F11 = np.ascontiguousarray(F11[np.ix_(order, order)]); F21 = F21[:, order]; F12 = F12[order]
        pc = partition(nodes, w, LEAF)
    else: pc = [(0, w)]
    nrm = np.linalg.norm(F11, 2); thr = [e * nrm for e in thr_eps]
    if len(pc) >= 3:
        Lf, Uf = lu_nopiv(F11); _, flr, _ = blr(F11, Lf, Uf, pc, thr); f11 = flr * (2 / 3 * w ** 3)
    else: f11 = np.full(nq, 2 / 3 * w ** 3)
    rb = [c for c in np.array_split(np.arange(m), max(1, int(np.ceil(m / LEAF))))] if m else []
    cb = [c for c in np.array_split(np.arange(mc), max(1, int(np.ceil(mc / LEAF))))] if mc else []
    tot = f11.copy(); rel = np.zeros(nq); nrel = 0
    for (s, e) in pc:
        bk = e - s
        rL = np.array([cnt(la.svdvals(F21[c][:, s:e]), thr) for c in rb]).reshape(len(rb), nq); bi = np.array([len(c) for c in rb], float)
        rU = np.array([cnt(la.svdvals(F12[s:e][:, c]), thr) for c in cb]).reshape(len(cb), nq); bj = np.array([len(c) for c in cb], float)
        for q in range(nq):
            tot[q] += np.minimum(bi * bk * bk, rL[:, q] * bk * bk + 4 * bi * bk * rL[:, q]).sum() + np.minimum(bj * bk * bk, rU[:, q] * bk * bk + 4 * bj * bk * rU[:, q]).sum()
            if len(rb) and len(cb):
                R1, R2 = np.meshgrid(rL[:, q], rU[:, q], indexing='ij'); Bi, Bj = np.meshgrid(bi, bj, indexing='ij'); mn = np.minimum(R1, R2)
                tot[q] += np.minimum(2 * Bi * Bj * bk, 2 * mn * Bi * Bj + 2 * R1 * R2 * (bk + Bi)).sum()
            if len(rb): rel[q] += (rL[:, q] / np.minimum(bi, bk)).sum()
        nrel += len(rb)
    return dense, tot / dense, rel / max(nrel, 1), m


def sample_fronts(L, U, st, en, wd, bd, fl, nsamp=10):
    Ud = U.diagonal(); Ftot = fl.sum(); f = wd + bd
    print('   flop share by pivot width  [1-15 | 16-63 | 64-127 | 128-255 | 256+]: ' + ' | '.join(f'{fl[(wd>=lo)&(wd<hi)].sum()/Ftot:.3f}' for lo, hi in ((1, 16), (16, 64), (64, 128), (128, 256), (256, 1e9))))
    print('   flop share by front order  [<64 | 64-255 | 256-511 | 512-1023 | 1024+]: ' + ' | '.join(f'{fl[(f>=lo)&(f<hi)].sum()/Ftot:.3f}' for lo, hi in ((0, 64), (64, 256), (256, 512), (512, 1024), (1024, 1e9))))
    o = np.argsort(-fl); cs = np.cumsum(fl[o]) / Ftot; picks = [int(o[np.searchsorted(cs, (k + 0.5) / nsamp)]) for k in range(nsamp)]
    print(f'   BLR flop model on {nsamp} whole fronts taken at the flop-weighted quantiles 5%,15%,...,95% (fronts sorted by flops; each stands for {100//nsamp}% of all factor flops)')
    print('     pivot w  border m   BLR/dense flops at eps = ' + ' '.join(f'{e:.0e}' for e in EPS) + '    | mean border-block rank / min(block, pivot cluster)')
    acc = np.zeros(len(EPS))
    for sidx in picks:
        dense, ratio, rel, m = front_model(L, U, Ud, int(st[sidx]), int(en[sidx]), EPS); acc += np.minimum(ratio, 1.0)
        print(f'     {int(wd[sidx]):7d} {m:9d}   ' + ' '.join(f'{v:8.3f}' for v in ratio) + '              | ' + ' '.join(f'{v:5.2f}' for v in rel))
    print('   => whole-factor BLR flop estimate (each front capped at dense): ' + ' '.join(f'{v:.3f}' for v in acc / nsamp) + '  at eps ' + ' '.join(f'{e:.0e}' for e in EPS))


def main():
    case = sys.argv[1]; ntop = int(sys.argv[2]) if len(sys.argv) > 2 else 3; t0 = time.time()
    A, kind = load(case); n = A.shape[0]
    perm = nd_perm(surrogate(A)); B = sp.csc_matrix(A[perm][:, perm]); t1 = time.time()
    lu = sla.splu(B, permc_spec='NATURAL', diag_pivot_thresh=0.0, options=dict(SymmetricMode=True)); t2 = time.time()
    offdiag = int((lu.perm_r != lu.perm_c).sum())
    L = lu.L.tocsc(); L.sort_indices(); U = lu.U.tocsr(); U.sort_indices()
    cc = np.diff(L.indptr); has = cc > 1; first = np.full(n, -1, np.int64); first[has] = L.indices[L.indptr[:-1][has] + 1]
    join = (first[:-1] == np.arange(1, n)) & (cc[1:] == cc[:-1] - 1)
    st = np.r_[0, np.where(~join)[0] + 1]; en = np.r_[st[1:], n]; wd = (en - st).astype(float); bd = cc[st] - wd
    fl = 2 / 3 * wd ** 3 + 2 * wd ** 2 * bd + 2 * wd * bd ** 2; piv = 2 / 3 * wd ** 3; Ftot = fl.sum()
    pos2orig = perm[np.argsort(lu.perm_c)]
    print(f'[{case}] n={n} nnz={A.nnz}  ND {t1-t0:.1f}s  SuperLU {t2-t1:.1f}s  nnz(L+U)={L.nnz+U.nnz-n}  off-diagonal pivots {offdiag}  '
          f'supernodes {len(st)}  widest {int(wd.max())}  front-flop model total {Ftot:.2e}')
    for k in (128, 256, 512):
        print(f'   fronts with pivot width >= {k}: {int((wd>=k).sum())}, share of front flops {fl[wd>=k].sum()/Ftot:.3f}, of which pivot blocks {piv[wd>=k].sum()/Ftot:.3f}')
    sample_fronts(L, U, st, en, wd, bd, fl)
    sel = np.argsort(-piv)[:ntop]
    for sidx in sel:
        a, b = int(st[sidx]), int(en[sidx]); w = b - a
        if w < 100: continue
        Lc = L[:, a:b].tocoo(); m = Lc.row < b; L11 = np.zeros((w, w)); L11[Lc.row[m] - a, Lc.col[m]] = Lc.data[m]
        Ur = U[a:b, :].tocoo(); m = Ur.col < b; U11 = np.zeros((w, w)); U11[Ur.row[m], Ur.col[m] - a] = Ur.data[m]
        comp = np.bincount(kind[pos2orig[a:b]], minlength=4).tolist() if kind is not None else 'n/a'
        analyse(f'{case} front [{a},{b}) border {int(bd[sidx])}', L11 @ U11, comp, piv[sidx] / Ftot)
    print(f'[{case}] done in {time.time()-t0:.1f}s wall, peak RSS {resource.getrusage(resource.RUSAGE_SELF).ru_maxrss/1024:.0f} MB')


if __name__ == '__main__':
    main()
