"""Circuit matrices of the SuiteSparse collection that are mirrored in public GitHub repositories (sparse.tamu.edu is not
reachable from this machine): Sandia/ASIC_100k (sheldonucr/GLU_public), Hamm/add20 (chenxm1986/nicslu), Hamm/add32
(GLU_public), Rajat/rajat01, Rajat/rajat19, Sandia/adder_dcop_05 (DrTimothyAldenDavis/SuiteSparse, ParU/Matrix).
Per matrix: structure; block triangular form (maximum transversal + strongly connected components); exact symbolic counts on
pattern(A+A^T) under AMD and METIS ND, whole and per BTF block; the actual SuperLU factor (threshold pivoting 1e-3) under the
AMD order; f32 factor + f64 refinement; a matrix-level PROXY of B1: G = large connected sets of 'resistor-like' rows
(symmetric row/column, positive diagonal, non-positive off-diagonals), L = the rest.
Run: python3 -I ss.py <a.mtx> [...]
"""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
import scipy.io

def ir_steps(A, b, solve, tol=1e-12, maxit=30):
    x = np.zeros_like(b); nA = abs(A).sum(axis=1).max(); nb = np.abs(b).max()
    for k in range(maxit):
        r = b - A @ x; eta = np.abs(r).max() / (nA * np.abs(x).max() + nb)
        if eta <= tol: return k
        if not np.isfinite(eta): return None
        s = np.abs(r).max(); x = x + s * solve(r / s)
    return None

for path in sys.argv[1:]:
    t0 = time.time()
    if open(path).readline().startswith('%%MatrixMarket'): A = sp.csc_matrix(scipy.io.mmread(path, spmatrix=True)).astype(float)
    else:
        raw = np.loadtxt(path, comments='%'); hdr = raw[0].astype(int); raw = raw[1:]
        A = sp.coo_matrix((raw[:, 2], (raw[:, 0].astype(int) - 1, raw[:, 1].astype(int) - 1)), shape=(hdr[0], hdr[1])).tocsc()
    A.eliminate_zeros(); n = A.shape[0]
    P = sp.csc_matrix((np.ones(A.nnz), A.indices, A.indptr), shape=A.shape); sym = (P.multiply(P.T)).nnz / P.nnz
    zd = int((A.diagonal() == 0).sum()); deg = np.diff(A.tocsr().indptr)
    print(f'\n[{os.path.basename(path)}] n={n} nnz={A.nnz} pattern symmetry {sym:.2f} zero diagonals {zd} max row count {deg.max()} rows with > 100 entries {int((deg > 100).sum())}')
    # BTF
    match = csg.maximum_bipartite_matching(sp.csr_matrix(P), perm_type='row')     # match[j] = row matched to column j
    if (match < 0).any(): print('  structurally singular; BTF skipped'); B = A
    else: B = A[match]                                                             # zero-free diagonal
    nc, lab = csg.connected_components(sp.csr_matrix(B), directed=True, connection='strong'); sz = np.bincount(lab)
    co = B.tocoo(); same = lab[co.row] == lab[co.col]; BD = sp.coo_matrix((co.data[same], (co.row[same], co.col[same])), shape=B.shape).tocsc()
    print(f'  BTF: {nc} blocks, largest {sz.max()} ({sz.max()/n:.1%} of n), singletons {int((sz == 1).sum())}')
    st = {}
    for lab_, Mx in (('whole', B), ('BTF blocks', BD)):
        for h in ('AMD', 'ND'):
            s = exact_stats(Mx, h); st[(lab_, h)] = s; print(row(lab_, s, A.nnz))
    sa = st[('whole', 'AMD')]; p = sa['perm']
    try:
        Bp = sp.csc_matrix(B[p][:, p]); lu = sla.splu(Bp, permc_spec='NATURAL', diag_pivot_thresh=1e-3)
        Lc = np.diff(lu.L.tocsc().indptr).astype(float); Ur = np.diff(lu.U.tocsr().indptr).astype(float); Fa = float(((Lc - 1) * (Ur - 1)).sum())
        offp = int((lu.perm_r != np.arange(n)).sum())
        inv = sla.LinearOperator((n, n), matvec=lu.solve, rmatvec=lambda v: lu.solve(v, 'T')); kap = sla.onenormest(inv) * abs(Bp).sum(axis=0).max()
        lu32 = sla.splu(Bp.astype(np.float32), permc_spec='NATURAL', diag_pivot_thresh=1e-3)
        b = np.random.default_rng(3).standard_normal(n); k = ir_steps(Bp, b, lambda r: lu32.solve(r.astype(np.float32)).astype(np.float64))
        print(f'  actual SuperLU (AMD order, threshold 1e-3): L+U={lu.L.nnz + lu.U.nnz - n} F={Fa:.3e} off-diagonal pivots {offp} | cond_1 ~ {kap:.1e} | f32 factor + f64 refinement to 1e-12: {k} steps')
    except Exception as e: print('  numeric factor failed:', repr(e)[:100])
    # B1 proxy
    Ar = A.tocsr(); D = (A - A.T); D.eliminate_zeros(); asym_row = np.diff(sp.csr_matrix(abs(D) > 1e-12 * abs(A).max()).indptr) > 0
    offpos = np.diff(sp.csr_matrix((A - sp.diags(A.diagonal())) > 0).indptr) > 0
    rl = (~asym_row) & (~offpos) & (A.diagonal() > 0)
    Rg = sp.csr_matrix(P)[rl][:, rl]; ncr, labr = csg.connected_components(Rg, directed=False); szr = np.bincount(labr) if rl.any() else np.array([0])
    big = np.where(szr >= 64)[0]; isG = np.zeros(n, bool); isG[np.where(rl)[0][np.isin(labr, big)]] = True
    print(f'  resistor-like rows: {rl.mean():.1%} of n; connected sets >= 64 rows: {len(big)}, holding {isG.sum()} rows (largest {szr.max()})')
    if 64 <= isG.sum() < n - 8 and zd == 0:
        iG = np.where(isG)[0]; iL = np.where(~isG)[0]; ALL = A[iL][:, iL].tocsc(); AGG = A[iG][:, iG].tocsc(); AGL = A[iG][:, iL].tocsr()
        sL = min((exact_stats(ALL, h) for h in ('AMD', 'ND')), key=lambda s: s['F'] + s['S']); sG = exact_stats(AGG, 'AMD')
        bf = min((st[('whole', h)] for h in ('AMD', 'ND')), key=lambda s: s['F'] + s['S'])
        print(row('L (proxy)', sL, ALL.nnz)); print(row('G (proxy mesh)', sG, AGG.nnz))
        try:
            solveL = factor(ALL, sL['perm']); solveG = factor(AGG, sG['perm'])
            def Minv(v):
                y = np.empty(n); yL = solveL(v[iL]); y[iL] = yL; y[iG] = solveG(v[iG] - AGL @ yL); return y
            b = np.random.default_rng(1).standard_normal(n); x, g, r, h = fgmres(lambda v: A @ v, b, Minv, m=80)
            own = sL['F'] + g * (sL['S'] + sG['S'] + A.nnz) + g * g * n; full = bf['F'] + bf['S']
            print(f'  B1 proxy: kill ratio F_LL/F_full = {sL["F"]/bf["F"]:.3f}; FGMRES its to 1e-6 / 1e-10 = {its_to(h, 1e-6)} / {g if h[-1] < 1e-10 else None}; cost+orth {own:.2e} vs {full:.2e} -> {full/own:.1f}x')
        except Exception as e: print('  B1 proxy failed:', repr(e)[:100])
    print(f'  [{time.time()-t0:.1f} s]')
