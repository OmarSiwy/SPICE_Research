"""Round-4 'bigdesigns' counting library. fast_stats gives the same numbers as round 3's lib.exact_stats (checked in
check_fast.py) but never stores L: memory is O(nnz(A)), time O(nnz(L)). relax_table measures inverted-pivot-block solve
levels on amalgamated supernodes. Counts only."""
import os, ctypes, time
import numpy as np, scipy.sparse as sp
from cvxopt import amd as cv_amd
import pymetis
import lib
HERE = os.path.dirname(os.path.abspath(__file__))
_so = ctypes.CDLL(f'{HERE}/libsymb.so')
_P64 = np.ctypeslib.ndpointer(np.int64, flags='C'); _P32 = np.ctypeslib.ndpointer(np.int32, flags='C')
_so.symb.argtypes = [ctypes.c_int64, _P64, _P32, _P64, _P64, _P64]; _so.symb.restype = ctypes.c_int
_so.heights.argtypes = [ctypes.c_int64, _P64, _P64, _P64]


def sym_pattern(A):
    A = sp.csc_matrix(A); n = A.shape[0]
    P = sp.csc_matrix((np.ones(A.nnz, np.int8), A.indices, A.indptr), shape=A.shape)
    P = (P + P.T).tocoo(); m = P.row != P.col
    S = sp.csc_matrix((np.ones(int(m.sum()), np.int8), (P.row[m], P.col[m])), shape=(n, n)); S.sum_duplicates(); S.sort_indices()
    return S


def order(S, how):
    n = S.shape[0]
    if how == 'AMD':
        return np.array(cv_amd.order(lib._cvx_lower(lib.surrogate(S)))).ravel().astype(np.int64)
    perm, _ = pymetis.nested_dissection(xadj=S.indptr.astype(np.int64).tolist(), adjncy=S.indices.astype(np.int64).tolist())
    return np.asarray(perm, np.int64)


def fast_stats(A, how='AMD', perm=None, kind=None, keep=False, S=None):
    if S is None: S = sym_pattern(A)
    n = S.shape[0]
    if perm is None: perm = order(S, how)
    parent = np.empty(n, np.int64); cc = np.empty(n, np.int64)
    rc = _so.symb(n, np.ascontiguousarray(S.indptr, np.int64), np.ascontiguousarray(S.indices, np.int32), np.ascontiguousarray(perm, np.int64), parent, cc)
    assert rc == 0
    h = np.zeros(3, np.int64); _so.heights(n, parent, cc, h)
    r = (cc - 1).astype(float); F = float((r * r).sum())
    out = dict(F=F, S=int(2 * cc.sum() - n), depth=int(h[0]), sdepth=int(h[1]), sdepth_r3=int(h[2]), wmax=int(cc.max()) if n else 0,
               share={k: float((r * r)[r >= k].sum() / max(F, 1.0)) for k in (16, 64, 256)}, perm=perm, n=n, how=how)
    if kind is not None: out['Fkind'] = (np.bincount(kind[perm], weights=r * r, minlength=4) / max(F, 1.0)).tolist()
    if keep: out['parent'] = parent; out['cc'] = cc
    return out


def row(label, s, nnzA):
    return (f'  {label:26s} {s["how"]:4s} n={s["n"]:8d} F={s["F"]:.3e} L+U={s["S"]:11d} F/n={s["F"]/max(s["n"],1):8.0f} F/(L+U)={s["F"]/max(s["S"],1):7.1f} fill={s["S"]/max(nnzA,1):5.1f}x '
            f'depth={s["depth"]:6d} sn-depth={s["sdepth"]:5d} (r3 rule {s["sdepth_r3"]:5d}) widest={s["wmax"]:5d} F-share(>=16/64/256)={s["share"][16]:.2f}/{s["share"][64]:.2f}/{s["share"][256]:.2f}')


def relax_table(parent, cc, Bs=(1, 4, 16, 64, 256), leafNs=(0, 32), zs=(None,), verbose=True, label=''):
    """Inverted pivot blocks on amalgamated supernodes. A block with k pivots and m rows below them is stored as a dense
    trapezoid: k(k+1)/2 + k m entries (its inverted pivot block has the same k(k+1)/2). Fundamental supernodes store
    exactly nnz(L). Relaxations:
      leafN : every maximal etree subtree with at most leafN columns becomes one block (round 3's F1 'bottom subtrees')
      B     : going up the tree, a block absorbs its tallest child block while the merged pivot count stays <= B
              (round 3's X1 'relaxed chains', made independent of column numbering); z bounds the zeros added per merge
              as a fraction of the two blocks' entries (None = unbounded).
    levels = height of the block tree = dependent block steps per triangle; products for both triangles = 2(2 levels - 1)."""
    n = parent.size; pl = parent.tolist(); cl = cc.tolist()
    nchild = np.bincount(parent[parent >= 0], minlength=n).tolist()
    # fundamental supernodes (postorder-invariant): j joins its parent p when p has one child and cc[p] == cc[j]-1
    sn = [0] * n; top = []; k_ = []; ns = 0
    rep = list(range(n))            # representative (top column) found by walking up
    head = [-1] * n
    for j in range(n - 1, -1, -1):  # parents before children
        p = pl[j]
        if p >= 0 and nchild[p] == 1 and cl[p] == cl[j] - 1: sn[j] = sn[p]; k_[sn[j]] += 1
        else: sn[j] = ns; ns += 1; top.append(j); k_.append(1)
    # block arrays over fundamental supernodes; index order: created top-down, so iterate reversed for bottom-up
    m_ = [cl[t] - 1 for t in top]; par = [sn[pl[t]] if pl[t] >= 0 else -1 for t in top]
    nnzL = int(cc.sum()); base = sum(k * (k + 1) // 2 + k * m for k, m in zip(k_, m_)); assert base == nnzL, (base, nnzL)
    kids = [[] for _ in range(ns)]
    for s in range(ns):
        if par[s] >= 0: kids[par[s]].append(s)
    sub = k_[:]                      # columns in the subtree
    for s in range(ns - 1, -1, -1):  # NOTE: ids were assigned parents-first, so reversed order is children-first
        if par[s] >= 0: sub[par[s]] += sub[s]
    rows = []
    for leafN in leafNs:
        for B in Bs:
            for z in zs:
                K = [0] * ns; St = [0] * ns; H = [0] * ns; alive = [True] * ns; hang = [None] * ns
                tot = 0; nb = 0; hmax = 0; kmax = 0
                for s in range(ns - 1, -1, -1):
                    if leafN and sub[s] <= leafN:
                        if par[s] >= 0 and sub[par[s]] <= leafN: alive[s] = False; continue      # swallowed by an ancestor's leaf block
                        K[s] = sub[s]; H[s] = 1; St[s] = K[s] * (K[s] + 1) // 2 + K[s] * m_[s]
                    else:
                        ch = [c for c in kids[s] if alive[c]]
                        k = k_[s]; hk = 0; best = -1
                        for c in ch:
                            if H[c] > hk: hk = H[c]; best = c
                        h = hk + 1; st = k * (k + 1) // 2 + k * m_[s]
                        if best >= 0 and B > 1 and K[best] + k <= B:
                            add = K[best] * (k + m_[s] - (St[best] - K[best] * (K[best] + 1) // 2) // max(K[best], 1))
                            if z is None or add <= z * (St[best] + st):
                                kk = K[best] + k; st = kk * (kk + 1) // 2 + kk * m_[s]; k = kk
                                alive[best] = False; tot -= St[best]; nb -= 1
                                others = max([H[c] for c in ch if c != best], default=0)
                                h = max(H[best], others + 1)
                        K[s] = k; H[s] = h; St[s] = st
                    tot += St[s]; nb += 1
                    if H[s] > hmax: hmax = H[s]
                    if K[s] > kmax: kmax = K[s]
                rows.append(dict(leafN=leafN, B=B, z=z, levels=hmax, blocks=nb, stored=tot, extra=tot / nnzL - 1, kmax=kmax, products=2 * (2 * hmax - 1)))
    if verbose:
        print(f'  inverted pivot blocks{label}: nnz(L)={nnzL}, fundamental supernodes {ns}')
        for r in rows:
            print(f'    leaf subtrees<={r["leafN"]:3d}  chain B={r["B"]:4d}  z={r["z"]}: levels {r["levels"]:5d}  blocks {r["blocks"]:7d}  extra stored {100*r["extra"]:6.1f}%  widest pivot block {r["kmax"]:5d}  products both triangles {r["products"]}')
    return rows
