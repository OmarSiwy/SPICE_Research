"""SRAM-PG power-delivery networks (ShenShan123/SRAM-PG): post-layout RC grids of real SRAM macros with REAL parasitic
resistance, ground capacitance and coupling capacitance, pulse load currents, ideal supplies behind 0.1 ohm ports.
Nothing is synthesised here. Measures, with the supply nodes eliminated (symmetric positive definite):
  exact fill / flops / depth / widest column under AMD and nested dissection, relaxed-supernode solve levels;
  2-norm condition number at DC and in transient (G + 2C/h at h = 1 ps, 10 ps (the deck's own step), 1 ns), raw and Jacobi-scaled;
  f32 direct factor: error of the first solve and refinement steps to a backward error of 1e-12;
  algebraic multigrid as a PCG preconditioner, five configurations, and Jacobi-PCG; cost per solve against a direct solve.
Run: python3 -I pdn4.py <deck.sp> [countsonly]"""
import sys, os, time, re, resource
from array import array
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
import fast, pyamg

def load(path):
    ids = {}; ra, rb, rv = array('q'), array('q'), array('d'); ca, cb, cv = array('q'), array('q'), array('d'); ii, iv = array('q'), array('d')
    vnodes = set(); pat = re.compile(r'[(),]')
    def nid(t):
        if t == '0': return -1
        i = ids.get(t)
        if i is None: i = ids[t] = len(ids)
        return i
    with open(path) as f:
        for line in f:
            c = line[:1]
            if c == 'R' or c == 'r':
                t = line.split(); ra.append(nid(t[1])); rb.append(nid(t[2])); rv.append(float(t[3]))
            elif c == 'C' or c == 'c':
                t = line.split(); ca.append(nid(t[1])); cb.append(nid(t[2])); cv.append(float(t[3]))
            elif c == 'I' or c == 'i':
                t = pat.sub(' ', line).split(); vals = [float(x) for x in t[3:] if x[0].isdigit() or x[0] in '-+.']
                ii.append(nid(t[1])); iv.append(max(abs(v) for v in vals[:2]) if vals else 0.0)
            elif c == 'V' or c == 'v':
                t = line.split(); vnodes.add(nid(t[1]))
    n = len(ids); ra, rb, ca, cb = (np.frombuffer(a, np.int64) for a in (ra, rb, ca, cb)); rv = np.frombuffer(rv); cv = np.frombuffer(cv)
    def lap(a, b, v):
        ok = (a >= 0) & (b >= 0); a2, b2, v2 = a[ok], b[ok], v[ok]
        M = sp.coo_matrix((np.concatenate([v2, v2, -v2, -v2]), (np.concatenate([a2, b2, a2, b2]), np.concatenate([a2, b2, b2, a2]))), shape=(n, n)).tocsr()
        dg = np.bincount(a[(b < 0) & (a >= 0)], weights=v[(b < 0) & (a >= 0)], minlength=n) + np.bincount(b[(a < 0) & (b >= 0)], weights=v[(a < 0) & (b >= 0)], minlength=n)
        return (M + sp.diags(dg)).tocsr()
    G = lap(ra, rb, 1.0 / np.maximum(rv, 1e-6)); C = lap(ca, cb, cv)
    keep = np.ones(n, bool); vl = [v for v in vnodes if v >= 0]; keep[vl] = False
    nc, lab = csg.connected_components(G, directed=False); good = np.isin(lab, np.unique(lab[vl])); idx = np.where(keep & good)[0]
    b = np.bincount(np.frombuffer(ii, np.int64)[np.frombuffer(ii, np.int64) >= 0], weights=np.frombuffer(iv)[np.frombuffer(ii, np.int64) >= 0], minlength=n)
    cgnd = int(((ca < 0) | (cb < 0)).sum())
    info = dict(nodes=n, R=len(rv), C_ground=cgnd, C_coupling=len(cv) - cgnd, I=len(iv), supplies=len(vl), floating_dropped=int((~good).sum()),
                r_min=float(rv.min()), r_max=float(rv.max()), c_total=float(cv.sum()))
    return G[idx][:, idx].tocsc(), C[idx][:, idx].tocsc(), b[idx], info

def cond2(P, scaled=False):
    if scaled:
        d = 1 / np.sqrt(P.diagonal()); P = sp.csc_matrix(sp.diags(d) @ P @ sp.diags(d))
    hi = sla.eigsh(P, k=1, which='LA', return_eigenvectors=False, tol=1e-4)[0]
    lo = sla.eigsh(P, k=1, sigma=0, which='LM', return_eigenvectors=False, tol=1e-4)[0]
    return hi / lo

def ir_steps(P, b, solve, tol=1e-12, maxit=30):
    x = np.zeros_like(b); nA = abs(P).sum(axis=1).max(); nb = np.abs(b).max()
    for k in range(maxit):
        r = b - P @ x; eta = np.abs(r).max() / (nA * np.abs(x).max() + nb)
        if eta <= tol: return k
        s = np.abs(r).max(); x = x + s * solve(r / s)
    return None

def pcg(P, b, Minv, rtol=1e-10, maxit=3000):
    x = np.zeros_like(b); r = b.copy(); z = Minv(r); p = z.copy(); rz = r @ z; n0 = np.linalg.norm(b)
    for k in range(maxit):
        Ap = P @ p; a = rz / (p @ Ap); x += a * p; r -= a * Ap
        if np.linalg.norm(r) < rtol * n0: return k + 1
        z = Minv(r); rz2 = r @ z; p = z + (rz2 / rz) * p; rz = rz2
    return None

AMG = {'SA default': lambda P: pyamg.smoothed_aggregation_solver(P, max_coarse=200),
       'SA theta=0.08, 2 sym. GS sweeps': lambda P: pyamg.smoothed_aggregation_solver(P, strength=('symmetric', {'theta': 0.08}), max_coarse=200,
            presmoother=('gauss_seidel', {'sweep': 'symmetric', 'iterations': 2}), postsmoother=('gauss_seidel', {'sweep': 'symmetric', 'iterations': 2})),
       'SA evolution strength': lambda P: pyamg.smoothed_aggregation_solver(P, strength=('evolution', {'k': 2, 'epsilon': 4.0}), max_coarse=200),
       'classical (Ruge-Stuben)': lambda P: pyamg.ruge_stuben_solver(P, strength=('classical', {'theta': 0.25}), max_coarse=200),
       'root-node': lambda P: pyamg.rootnode_solver(P, max_coarse=200)}

path = sys.argv[1]; countsonly = 'countsonly' in sys.argv; t0 = time.time()
G, C, b, info = load(path); n = G.shape[0]
print(f'[{os.path.basename(path)}] {info}\n  reduced SPD system: n={n} nnz(G)={G.nnz} nnz(G+C)={(G + C).nnz} [parsed in {time.time()-t0:.0f} s]', flush=True)
if b.max() == 0: b = np.random.default_rng(0).standard_normal(n)
for lab_, P in (('DC', G), ('transient pattern', (G + 2e11 * C).tocsc())):
    S = fast.sym_pattern(P); st = {}
    for h in ('AMD',) + (() if 'nond' in sys.argv else ('ND',)):
        st[h] = fast.fast_stats(P, h, S=S, keep=True); print(fast.row(f'grid, {lab_}', st[h], P.nnz), flush=True)
    best = min(st.values(), key=lambda s: s['F'] + s['S'])
    fast.relax_table(best['parent'], best['cc'], Bs=(1, 16, 64, 256), leafNs=(0,), label=f' (grid, {lab_}, {best["how"]})')
    if lab_ == 'DC': bestDC = best
    else: bestTR = best
if not countsonly:
    for lab_, P, best in (('DC', G.tocsc(), bestDC), ('h=1ns', (G + 2e9 * C).tocsc(), bestTR), ('h=10ps (deck step)', (G + 2e11 * C).tocsc(), bestTR), ('h=1ps', (G + 2e12 * C).tocsc(), bestTR)):
        k2 = cond2(P); k2s = cond2(P, True)
        s64 = factor(P, best['perm'], np.float64, 0.0); s32 = factor(P, best['perm'], np.float32, 0.0)
        x64 = s64(b); e32 = np.linalg.norm(s32(b) - x64) / np.linalg.norm(x64); k = ir_steps(P, b, s32)
        print(f'  {lab_:20s} cond2 {k2:.2e} (Jacobi-scaled {k2s:.2e}) | f32 factor: first-solve rel. error {e32:.1e}, refinement steps to 1e-12: {k}', flush=True)
        if lab_ in ('DC', 'h=10ps (deck step)'):
            direct = best['S']; d = 1 / P.diagonal(); jits = pcg(P, b, lambda r: d * r)
            print(f'      direct: Cholesky once {best["F"]/2:.2e}, then {direct:.2e} per solve (both triangles) | Jacobi-PCG its to 1e-10: {jits}' + (f' = {jits*(P.nnz+5*n)/direct:.1f} direct solves' if jits else ''))
            Pr = sp.csr_matrix(P)
            for nm, mk in AMG.items():
                try:
                    t1 = time.time(); ml = mk(Pr); cc = ml.cycle_complexity(); Mv = ml.aspreconditioner(cycle='V'); its = pcg(P, b, lambda r: Mv @ r, maxit=400)
                    res = []; ml.solve(b, tol=1e-10, maxiter=100, residuals=res); sa = len(res) - 1 if res[-1] < 1e-10 * res[0] else None
                    cost = (its or 0) * (cc * P.nnz + P.nnz + 5 * n)
                    print(f'      AMG {nm:32s}: levels {len(ml.levels)}, cycle cx {cc:.2f}; PCG its {its}; stand-alone V-cycles {sa}; per solve {cost:.2e} = {cost/direct:.1f} direct solves [{time.time()-t1:.0f}s]', flush=True)
                except Exception as e: print(f'      AMG {nm}: failed {e!r}')
print(f'[{time.time()-t0:.0f} s, max RSS {resource.getrusage(resource.RUSAGE_SELF).ru_maxrss/1e6:.2f} GB]')
