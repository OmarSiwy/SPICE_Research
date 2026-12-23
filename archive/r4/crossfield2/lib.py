"""Round-3 'netlists' shared library.
  Ckt          : element accumulator (R, C, linearised MOSFET) -> MNA pieces (ground / ideal sources eliminated)
  exact_stats  : exact symbolic LU counts on the pattern of A+A^T (CHOLMOD simplicial via cvxopt): F = sum r_k^2 (ESpice's
                 definition, src/solver/order.zig), L+U entries, etree height (= column dependency depth), widest column
  slu_stats    : round-2's counting method (SuperLU L/U of the numeric factor), kept for the cross-check
  suite        : orderings + B1 kill test + step-size sensitivity + f32 mesh factor + B2 per-lane ratio + ablations
All counts; no timings are claimed. Run scripts with python3 -I.
"""
import time, json, functools
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla
import scipy.sparse.csgraph as csg
from cvxopt import spmatrix, matrix, amd as cv_amd, cholmod
import pymetis

print = functools.partial(print, flush=True)
GND, SUP, SIG = -1, -2, -3          # ground, ideal DC supply (mesh seed), ideal signal source (not a seed)
T_WIRE, T_PDN, T_CELL = 0, 1, 2      # node kinds at creation


class Ckt:
    def __init__(self):
        self.types = []
        self.r = ([], [], [])            # i, j, ohms
        self.c = ([], [], [], [])        # i, j, farads, is_coupling
        self.m = ([], [], [], [], [], [])  # d, g, s, b, w, is_pmos

    def node(self, t=T_WIRE):
        self.types.append(t); return len(self.types) - 1

    def res(self, i, j, r):
        self.r[0].append(i); self.r[1].append(j); self.r[2].append(max(r, 1e-3))

    def cap(self, i, j, c, cc=False):
        self.c[0].append(i); self.c[1].append(j); self.c[2].append(c); self.c[3].append(cc)

    def mos(self, d, g, s, b, w=1.0, isp=False):
        for k, v in enumerate((d, g, s, b, w, isp)): self.m[k].append(v)

    def assemble(self, f_sw=0.15, seed=0):
        n = len(self.types)

        def pair(i, j, v):
            i = np.asarray(i, np.int64); j = np.asarray(j, np.int64); v = np.asarray(v, float)
            rows = np.concatenate([i, j, i, j]); cols = np.concatenate([i, j, j, i]); vals = np.concatenate([v, v, -v, -v])
            ok = (rows >= 0) & (cols >= 0)
            return sp.coo_matrix((vals[ok], (rows[ok], cols[ok])), shape=(n, n)).tocsc()

        ri, rj, rv = (np.asarray(a) for a in self.r)
        Glin = pair(ri, rj, 1.0 / rv.astype(float))
        ci, cj, cv, cc = (np.asarray(a) for a in self.c); cc = cc.astype(bool)
        Cgnd = pair(ci[~cc], cj[~cc], cv[~cc]); Ccc = pair(ci[cc], cj[cc], cv[cc])
        d, g, s, b = (np.asarray(a, np.int64) for a in self.m[:4]); w = np.asarray(self.m[4], float); isp = np.asarray(self.m[5], bool)
        rng = np.random.default_rng(seed); u = rng.random(n + 3)
        ug = u[g]; sw = ug < f_sw; high = ug > (1 + f_sw) / 2
        on = np.where(isp, ~high, high) & ~sw
        gm = np.where(sw, 1e-3, np.where(on, 1e-4, 0.0)) * w
        gds = np.where(sw, 5e-5, np.where(on, 1e-3, 1e-9)) * w
        rows = np.concatenate([d, d, d, s, s, s]); cols = np.concatenate([g, d, s, g, d, s])
        vals = np.concatenate([gm, gds, -(gm + gds), -gm, -gds, gm + gds])
        ok = (rows >= 0) & (cols >= 0)
        Gdev = sp.coo_matrix((vals[ok], (rows[ok], cols[ok])), shape=(n, n)).tocsc()
        Cgate = (pair(g, s, 0.4e-15 * w) + pair(g, d, 0.4e-15 * w) + pair(g, b, 0.1e-15 * w)).tocsc()
        Cdev = (Cgate + pair(d, b, 0.3e-15 * w) + pair(s, b, 0.3e-15 * w)).tocsc()
        # mesh rule: reachable through resistors from a supply pin (ground or an ideal DC supply) without crossing a device
        both = (ri >= 0) & (rj >= 0)
        Rg = sp.coo_matrix((np.ones(both.sum()), (ri[both], rj[both])), shape=(n, n))
        _, lab = csg.connected_components(Rg, directed=False)
        seed_nodes = np.concatenate([ri[(rj == GND) | (rj == SUP)], rj[(ri == GND) | (ri == SUP)]])
        seed_nodes = seed_nodes[seed_nodes >= 0]
        isG = np.isin(lab, np.unique(lab[seed_nodes])) if seed_nodes.size else np.zeros(n, bool)
        types = np.asarray(self.types, np.int8).copy()
        dev = np.zeros(n, bool)
        for a in (d, g, s, b): dev[a[a >= 0]] = True
        kind = np.where(isG, 3, np.where(types == T_CELL, 2, np.where(dev, 1, 0)))   # 0 wire interior, 1 device terminal, 2 cell internal, 3 mesh
        return dict(Glin=Glin, Gdev=Gdev, Cgnd=Cgnd, Cdev=Cdev, Cgate=Cgate, Ccc=Ccc, isG=isG, kind=kind,
                    counts=dict(n=n, R=len(rv), C=int((~cc).sum()), CC=int(cc.sum()), MOS=len(w)))


def A_of(M, alpha, cc=True):
    A = M['Glin'] + M['Gdev'] + alpha * (M['Cgnd'] + M['Cdev'])
    A = A + (alpha * M['Ccc'] if cc else alpha * sp.diags(M['Ccc'].diagonal()))
    return sp.csc_matrix(A)


# ---------------------------------------------------------------- orderings and exact counts
def surrogate(A):
    A = sp.csc_matrix(A); n = A.shape[0]
    P = sp.csc_matrix((np.ones(A.nnz), A.indices, A.indptr), shape=A.shape)
    P = (P + P.T).tocoo(); m = P.row != P.col
    r, c = P.row[m], P.col[m]
    deg = np.bincount(r, minlength=n).astype(float); ar = np.arange(n)
    return sp.coo_matrix((np.concatenate([-np.ones(r.size), deg + 1.0]), (np.concatenate([r, ar]), np.concatenate([c, ar]))), shape=(n, n)).tocsc()


def _cvx_lower(S):
    L = sp.tril(S).tocoo()
    return spmatrix(matrix(L.data.astype(float)), matrix(L.row.astype(np.int64)), matrix(L.col.astype(np.int64)), S.shape)


def nd_perm(S):
    S = sp.csr_matrix(S)
    adj = [S.indices[S.indptr[i]:S.indptr[i + 1]][S.indices[S.indptr[i]:S.indptr[i + 1]] != i] for i in range(S.shape[0])]
    perm, _ = pymetis.nested_dissection(adjacency=adj)
    return np.asarray(perm, np.int64)


def exact_stats(A, how='AMD', perm=None, kind=None):
    """exact symbolic counts on pattern(A+A^T). returns dict(F,S,depth,wmax,share,perm[,Fkind])"""
    n = A.shape[0]; S = surrogate(A); Sc = _cvx_lower(S)
    if perm is None:
        perm = np.array(cv_amd.order(Sc)).ravel().astype(np.int64) if how == 'AMD' else nd_perm(S)
    cholmod.options['supernodal'] = 0; cholmod.options['postorder'] = False; cholmod.options['nmethods'] = 1
    Fc = cholmod.symbolic(Sc, p=matrix([int(v) for v in perm], tc="i"))
    cholmod.numeric(Sc, Fc)
    L = cholmod.getfactor(Fc); cp, ri, xv = L.CCS
    cp = np.array(cp).ravel(); ri = np.array(ri).ravel()
    Ls = sp.csc_matrix((np.ones(ri.size, np.int8), ri, cp), shape=(n, n)); Ls.sort_indices()
    cp, ri = Ls.indptr, Ls.indices
    r = (np.diff(cp) - 1).astype(float)
    F = float((r * r).sum()); Snz = int(2 * ri.size - n)
    parent = np.full(n, -1, np.int64); has = r > 0; parent[has] = ri[cp[:-1][has] + 1]
    lev = np.ones(n, np.int32); pl = parent.tolist(); ll = lev.tolist()
    for j in range(n):
        p = pl[j]
        if p >= 0 and ll[p] <= ll[j]: ll[p] = ll[j] + 1
    nc = np.bincount(parent[parent >= 0], minlength=n).tolist(); rl = r.astype(np.int64).tolist(); ls = [1] * n
    for j in range(n):
        p = pl[j]
        if p >= 0:
            c = ls[j] if (p == j + 1 and rl[p] == rl[j] - 1 and nc[p] == 1) else ls[j] + 1
            if c > ls[p]: ls[p] = c
    out = dict(F=F, S=Snz, sdepth=int(max(ls)) if n else 0, depth=int(max(ll)) if n else 0, wmax=int(r.max()) + 1 if n else 0,
               share={k: float((r * r)[r >= k].sum() / max(F, 1.0)) for k in (16, 64, 256)}, perm=perm, n=n, how=how)
    if kind is not None:
        out['Fkind'] = (np.bincount(kind[perm], weights=r * r, minlength=4) / max(F, 1.0)).tolist()
    return out


def slu_stats(A, how='MMD_AT_PLUS_A'):
    """round-2 method: numeric SuperLU, counts read from its L and U."""
    A = sp.csc_matrix(A); n = A.shape[0]
    lu = sla.splu(A, permc_spec=how, diag_pivot_thresh=0.0)
    Lc = np.diff(lu.L.tocsc().indptr).astype(float); Ur = np.diff(lu.U.tocsr().indptr).astype(float)
    Fj = (Lc - 1) * (Ur - 1); U = lu.U.tocsc(); lev = np.zeros(n, np.int32); ip, ix = U.indptr, U.indices
    for j in range(n):
        rr = ix[ip[j]:ip[j + 1]]; rr = rr[rr < j]
        lev[j] = 1 + (lev[rr].max() if rr.size else 0)
    w = np.minimum(Lc, Ur)
    return dict(F=float(Fj.sum()), S=int(lu.L.nnz + lu.U.nnz - n), depth=int(lev.max()), wmax=int(w.max()),
                share={k: float(Fj[w >= k].sum() / max(Fj.sum(), 1)) for k in (16, 64, 256)}, n=n, how='SLU-' + how[:3])


def row(label, s, nnzA):
    return (f'  {label:24s} {s["how"]:7s} n={s["n"]:8d} F={s["F"]:.3e} L+U={s["S"]:10d} F/n={s["F"]/max(s["n"],1):8.0f} fill={s["S"]/max(nnzA,1):5.1f}x '
            f'depth={s["depth"]:6d} sn-depth={s.get("sdepth", 0):5d} widest={s["wmax"]:5d} F-share(>=16/64/256)={s["share"][16]:.2f}/{s["share"][64]:.2f}/{s["share"][256]:.2f}')


# ---------------------------------------------------------------- Krylov
def fgmres(Aop, b, Minv, rtol=1e-10, m=60):
    n = b.size; V = np.zeros((m + 1, n)); Z = np.zeros((m, n)); H = np.zeros((m + 1, m))
    beta = np.linalg.norm(b); V[0] = b / beta; hist = []
    for j in range(m):
        Z[j] = Minv(V[j]); w = Aop(Z[j])
        for i in range(j + 1):
            H[i, j] = V[i] @ w; w -= H[i, j] * V[i]
        H[j + 1, j] = np.linalg.norm(w); V[j + 1] = w / max(H[j + 1, j], 1e-300)
        e1 = np.zeros(j + 2); e1[0] = beta
        y, *_ = np.linalg.lstsq(H[:j + 2, :j + 1], e1, rcond=None)
        r = np.linalg.norm(H[:j + 2, :j + 1] @ y - e1) / beta; hist.append(r)
        if r < rtol: break
    x = Z[:j + 1].T @ y
    return x, j + 1, np.linalg.norm(Aop(x) - b) / beta, hist


def its_to(hist, tol):
    for k, r in enumerate(hist):
        if r < tol: return k + 1
    return None


def factor(Mx, perm, dtype=np.float64, thresh=1e-3):
    B = sp.csc_matrix(Mx[perm][:, perm]).astype(dtype)
    lu = sla.splu(B, permc_spec='NATURAL', diag_pivot_thresh=thresh)
    def solve(v):
        y = np.empty(v.size); y[perm] = lu.solve(v[perm].astype(dtype)); return y
    return solve


def suite(name, M, alpha=2e11, nrhs=3, do_nd=True, do_krylov=True, mmax=60, fcap=6e9, out=None):
    t0 = time.time(); res = dict(name=name, counts=M['counts'], alpha=alpha)
    A = A_of(M, alpha); n = A.shape[0]; isG = M['isG']; kind = M['kind']
    iG = np.where(isG)[0]; iL = np.where(~isG)[0]
    kc = np.bincount(kind, minlength=4)
    print(f'\n[{name}] n={n} nnz(A)={A.nnz} elements={M["counts"]} | wire-interior {kc[0]}, device-terminal {kc[1]}, cell-internal {kc[2]}, mesh {kc[3]}')
    res.update(n=n, nnz=int(A.nnz), kinds=kc.tolist())
    Anocc = A_of(M, alpha, cc=False)
    ALL = A[iL][:, iL].tocsc(); PGG = (M['Glin'] + alpha * (M['Cgnd'] + M['Ccc']))[iG][:, iG].tocsc()
    hows = ('AMD', 'ND') if do_nd else ('AMD',)
    st = {}
    for lab, Mx, kd in (('full', A, kind), ('L = A minus mesh', ALL, None), ('mesh block P_GG', PGG, None),
                        ('full, coupling lumped', Anocc, None), ('L, coupling lumped', Anocc[iL][:, iL].tocsc(), None)):
        if Mx.shape[0] == 0: continue
        for how in hows:
            s = exact_stats(Mx, how, kind=kd); st[(lab, how)] = s; print(row(lab, s, Mx.nnz))
    res['stats'] = {f'{k[0]}|{k[1]}': {q: v for q, v in s.items() if q != 'perm'} for k, s in st.items()}
    best = lambda lab: min((st[(lab, h)] for h in hows if (lab, h) in st), key=lambda s: s['F'] + s['S'])
    bf, bL = best('full'), best('L = A minus mesh')
    fk = bf.get('Fkind'); print(f'  best full order {bf["how"]}: F by pivot kind  wire-interior {fk[0]:.2f}  device-terminal {fk[1]:.2f}  cell-internal {fk[2]:.2f}  mesh {fk[3]:.2f}')
    if iG.size == 0: print('  no mesh found by the rule; B1 not applicable'); return res
    bG = best('mesh block P_GG'); ratio = bL['F'] / max(bf['F'], 1.0)
    print(f'  B1 kill ratio F_LL(best)/F_full(best={bf["how"]}) = {ratio:.3f}  (dead if > 0.3) | mesh factor once: F={bG["F"]:.2e}')
    res.update(kill_ratio=ratio)
    if not do_krylov or bL['F'] > fcap: print('  Krylov part skipped (size)'); return res
    solveL = factor(ALL, bL['perm']); AGL = A[iG][:, iL].tocsr()
    def mk(solveG):
        def Minv(v):
            y = np.empty(n); yL = solveL(v[iL]); y[iL] = yL; y[iG] = solveG(v[iG] - AGL @ yL); return y
        return Minv
    Aop = lambda v: A @ v
    rng = np.random.default_rng(1); bs = [rng.standard_normal(n) for _ in range(nrhs)]
    def run(lab, solveG, rhs=bs):
        g6, g10, rr = [], [], []
        for b in rhs:
            x, g, r, h = fgmres(Aop, b, mk(solveG), m=mmax); g6.append(its_to(h, 1e-6) or 999); g10.append(g if h[-1] < 1e-10 else 999); rr.append(r)
        print(f'    {lab:46s} its to 1e-6 / 1e-10: median {int(np.median(g6)):3d} / {int(np.median(g10)):3d}  (all: {g10}, true res {max(rr):.1e})')
        return int(np.median(g6)), int(np.median(g10))
    kr = {}
    kr['exact'] = run('mesh factor at the same step, f64', factor(PGG, bG['perm']))
    kr['f32'] = run('mesh factor at the same step, f32', factor(PGG, bG['perm'], np.float32))
    for q in (1 / 16, 1 / 4, 4, 16, 256):
        Pq = (M['Glin'] + alpha * q * (M['Cgnd'] + M['Ccc']))[iG][:, iG].tocsc()
        kr[f'x{q:g}'] = run(f'mesh factor built at step size / {q:g}', factor(Pq, bG['perm']), rhs=bs[:1])
    g = kr['exact'][1]
    own = bL['F'] + g * (bL['S'] + A.nnz); full = bf['F'] + bf['S']
    print(f'  B1/B2 per Newton iteration (per lane): F_L + g (S_L + nnz A) = {own:.3e}  vs best full refactor+solve {full:.3e}  -> {full/own:5.1f}x '
          f'| cost/nnz(A): {own/A.nnz:.1f} vs {full/A.nnz:.1f}')
    own1 = bL['F'] + g * (bL['S'] + bG['S'] + A.nnz)
    print(f'  B1 single run incl. the mesh solve: {own1:.3e} -> {full/own1:5.1f}x')
    res.update(krylov=kr, own=own, own1=own1, full=full)
    # N2: B1 whose cell-block factor also has every coupling capacitor lumped to ground (exact A in the Krylov loop)
    bLn = best('L, coupling lumped')
    if bLn['F'] < 0.5 * bL['F']:
        solveLn = factor(Anocc[iL][:, iL].tocsc(), bLn['perm']); solveGx = factor(PGG, bG['perm'])
        def Minv2(v):
            y = np.empty(n); yL = solveLn(v[iL]); y[iL] = yL; y[iG] = solveGx(v[iG] - AGL @ yL); return y
        g6, g10 = [], []
        for b in bs[:2]:
            x, gg, r, h = fgmres(Aop, b, Minv2, m=max(mmax, 100)); g6.append(its_to(h, 1e-6) or 999); g10.append(gg if h[-1] < 1e-10 else 999)
        g2 = int(np.median(g10)); cost2 = bLn['F'] + g2 * (bLn['S'] + bG['S'] + A.nnz)
        print(f'  N2 torn + coupling-lumped cell block: F_L={bLn["F"]:.2e} (B1 F_L {bL["F"]:.2e}); its to 1e-6 / 1e-10 = {int(np.median(g6))} / {g2}; cost {cost2:.3e} -> {full/cost2:.1f}x vs full, {own1/cost2:.1f}x vs B1')
        res.update(n2=dict(F=bLn['F'], g6=int(np.median(g6)), g10=g2, cost=cost2))
    # N1: coupling-lumped preconditioner (factor A with every coupling capacitor lumped to ground; GMRES on the exact A)
    bn = best('full, coupling lumped')
    if bn['F'] < 0.7 * bf['F'] and bn['F'] < fcap:
        solveN = factor(Anocc, bn['perm']); g6, g10 = [], []
        for b in bs[:2]:
            x, gg, r, h = fgmres(Aop, b, solveN, m=mmax); g6.append(its_to(h, 1e-6) or 999); g10.append(gg if h[-1] < 1e-10 else 999)
        cost = bn['F'] + int(np.median(g10)) * (bn['S'] + A.nnz)
        print(f'  N1 coupling-lumped preconditioner: F={bn["F"]:.2e} (full {bf["F"]:.2e}); its to 1e-6 / 1e-10 = {int(np.median(g6))} / {int(np.median(g10))}; cost {cost:.3e} -> {full/cost:.1f}x')
        res.update(n1=dict(F=bn['F'], g6=int(np.median(g6)), g10=int(np.median(g10)), cost=cost))
    else:
        print(f'  N1 coupling-lumped preconditioner: no fill gain (F {bn["F"]:.2e} vs {bf["F"]:.2e}); not run')
    print(f'  [{time.time()-t0:.1f} s]')
    if out: json.dump(res, open(out, 'w'), default=float)
    return res
