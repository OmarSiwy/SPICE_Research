"""Shared helpers for the round-3 'formulations' scripts. Counts only; no wall-time claims.
Depth unit: one dependent step = one level of a level schedule, or one sparse/dense matrix-vector product.
"""
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla
import pymetis


def nd_perm(S):
    S = sp.csr_matrix(S); S = abs(S) + abs(S.T); S.setdiag(0); S.eliminate_zeros()
    adj = [S.indices[S.indptr[i]:S.indptr[i + 1]] for i in range(S.shape[0])]
    perm, _ = pymetis.nested_dissection(adjacency=adj)
    return np.asarray(perm)


def tri_levels(T, lower=True):
    """level-schedule depth of a sparse triangular solve (T csc or csr; uses csr rows)."""
    T = sp.csr_matrix(T); n = T.shape[0]; ip, ix = T.indptr, T.indices
    lev = np.zeros(n, np.int32)
    rng = range(n) if lower else range(n - 1, -1, -1)
    for i in rng:
        c = ix[ip[i]:ip[i + 1]]
        c = c[c < i] if lower else c[c > i]
        lev[i] = 1 + (lev[c].max() if c.size else 0)
    return int(lev.max()), lev


def lu_stats(A, how, perm=None, thresh=None):
    """how: 'COLAMD' (partial pivoting) | 'MMD' (MMD on A+A^T, diagonal pivots) | 'ND' (METIS, diagonal pivots) | 'GIVEN'.
    returns dict: F multiply-adds of the factorization, S = nnz(L+U), depth_f = critical path of the column factorization,
    dL/dU = level-schedule depth of the two triangular solves, lu, p (symmetric permutation applied before splu)."""
    A = sp.csc_matrix(A); n = A.shape[0]; p = None
    if how == 'COLAMD':
        lu = sla.splu(A, permc_spec='COLAMD', diag_pivot_thresh=1.0 if thresh is None else thresh)
    elif how == 'MMD':
        lu = sla.splu(A, permc_spec='MMD_AT_PLUS_A', diag_pivot_thresh=0.0 if thresh is None else thresh)
    else:
        p = nd_perm(A) if how == 'ND' else perm
        lu = sla.splu(sp.csc_matrix(A[p][:, p]), permc_spec='NATURAL', diag_pivot_thresh=0.0 if thresh is None else thresh)
    L = lu.L.tocsc(); U = lu.U.tocsc()
    Lc = np.diff(L.indptr).astype(float); Ur = np.diff(lu.U.tocsr().indptr).astype(float)
    F = float(((Lc - 1) * (Ur - 1)).sum()); S = int(L.nnz + U.nnz)
    lev = np.zeros(n, np.int32); ip, ix = U.indptr, U.indices
    for j in range(n):
        r = ix[ip[j]:ip[j + 1]]; r = r[r < j]
        lev[j] = 1 + (lev[r].max() if r.size else 0)
    dL, _ = tri_levels(L, True); dU, _ = tri_levels(U, False)
    return dict(F=F, S=S, depth_f=int(lev.max()), dL=dL, dU=dU, lu=lu, p=p, how=how, wmax=int(np.minimum(Lc, Ur).max()))


def solver(st):
    """returns x = A^-1 b for a lu_stats result (handles the symmetric pre-permutation)."""
    lu, p = st['lu'], st['p']
    if p is None: return lu.solve
    def f(v):
        y = np.empty_like(v); y[p] = lu.solve(v[p]); return y
    return f


def cond1(A, st):
    """1-norm condition estimate (Hager/Higham via onenormest) using an existing factor."""
    n = A.shape[0]; s = solver(st); lu, p = st['lu'], st['p']
    def st_T(v):
        if p is None: return lu.solve(v, 'T')
        y = np.empty_like(v); y[p] = lu.solve(v[p], 'T'); return y
    op = sla.LinearOperator((n, n), matvec=s, rmatvec=st_T)
    return float(sla.norm(sp.csc_matrix(A), 1) * sla.onenormest(op))


def ruiz(A, its=12):
    """row/column equilibration (Ruiz); returns Dr A Dc as csc."""
    A = sp.csr_matrix(A, dtype=float).copy(); n = A.shape[0]
    for _ in range(its):
        r = np.sqrt(np.maximum(abs(A).max(axis=1).toarray().ravel(), 1e-300))
        c = np.sqrt(np.maximum(abs(A).max(axis=0).toarray().ravel(), 1e-300))
        A = sp.diags(1 / r) @ A @ sp.diags(1 / c)
    return sp.csc_matrix(A)


def fgmres(Aop, b, Minv, rtol=1e-10, m=200):
    """flexible GMRES, right preconditioned, modified Gram-Schmidt. returns x, iterations, true relative residual."""
    n = b.size; V = np.zeros((m + 1, n)); Z = np.zeros((m, n)); H = np.zeros((m + 1, m))
    beta = np.linalg.norm(b); V[0] = b / beta; r = 1.0
    for j in range(m):
        Z[j] = Minv(V[j]); w = Aop(Z[j])
        if not np.all(np.isfinite(w)): return None, m + 1, np.inf
        for i in range(j + 1):
            H[i, j] = V[i] @ w; w -= H[i, j] * V[i]
        H[j + 1, j] = np.linalg.norm(w); V[j + 1] = w / max(H[j + 1, j], 1e-300)
        e1 = np.zeros(j + 2); e1[0] = beta
        y, *_ = np.linalg.lstsq(H[:j + 2, :j + 1], e1, rcond=None)
        r = np.linalg.norm(H[:j + 2, :j + 1] @ y - e1) / beta
        if r < rtol: break
    x = Z[:j + 1].T @ y
    return x, j + 1, float(np.linalg.norm(Aop(x) - b) / beta)
