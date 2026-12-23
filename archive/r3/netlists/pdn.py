"""Real power-grid netlists (UMN-EDA/BeGAN-benchmarks, 'real-circuit-benchmarks': PDN of OpenROAD-flow designs, static:
resistors, load current sources at the cell rails, voltage sources at the top-metal bumps; no capacitors in the data).
Measures on the conductance matrix with the bump nodes eliminated (SPD):
  fill / flops / depth / widest column under AMD and METIS nested dissection (exact counts);
  2-norm condition number at DC, raw and Jacobi-scaled; the same with a SYNTHETIC 1 fF on every lowest-metal node at h = 10 ps, 1 ns;
  f32 direct factor: iterative-refinement steps to a normwise backward error of 1e-12 (f64 residual), real load currents as b;
  smoothed-aggregation AMG: complexities, PCG iterations (one V-cycle) and stand-alone V-cycles to 1e-10; Jacobi-PCG iterations.
Run: python3 -I pdn.py <file.sp.gz> [...]
"""
import sys, os, gzip, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
import pyamg

def load(path):
    ids = {}; ri, rj, rv = [], [], []; cur = {}; vs = set(); layers = {}
    def nid(t):
        i = ids.get(t)
        if i is None:
            i = ids[t] = len(ids); L = t.split('_')[1] if t.count('_') >= 3 else '?'; layers[L] = layers.get(L, 0) + 1
        return i
    for line in gzip.open(path, 'rt'):
        t = line.split()
        if len(t) < 4: continue
        k = t[0][0]
        if k == 'R': ri.append(nid(t[1])); rj.append(nid(t[2])); rv.append(float(t[3]))
        elif k == 'I': cur[nid(t[1])] = cur.get(nid(t[1]), 0.0) + float(t[3])
        elif k == 'V': vs.add(nid(t[1]))
    n = len(ids); ri = np.array(ri); rj = np.array(rj); g = 1.0 / np.maximum(np.array(rv), 1e-4)
    G = sp.coo_matrix((np.concatenate([g, g, -g, -g]), (np.concatenate([ri, rj, ri, rj]), np.concatenate([ri, rj, rj, ri]))), shape=(n, n)).tocsr()
    keep = np.ones(n, bool); keep[list(vs)] = False
    nc, lab = csg.connected_components(G, directed=False); good = np.isin(lab, np.unique(lab[list(vs)])); keep &= good
    idx = np.where(keep)[0]; b = np.zeros(n)
    for i, v in cur.items(): b[i] = v
    low = np.zeros(n, bool); names = list(ids)
    lowest = min((L for L in layers if L.startswith('m') or L.startswith('M')), key=lambda L: int(''.join(ch for ch in L if ch.isdigit()) or 99))
    for t, i in ids.items():
        if f'_{lowest}_' in t: low[i] = True
    return G[idx][:, idx].tocsc(), b[idx], low[idx], dict(nodes=n, R=len(rv), I=len(cur), V=len(vs), islands_dropped=int((~good).sum()), layers=layers, lowest=lowest,
                                                          r_min=float(np.min(rv)), r_max=float(np.max(rv)))

def cond2(P, scaled=False):
    if scaled:
        d = 1 / np.sqrt(P.diagonal()); P = sp.csc_matrix(sp.diags(d) @ P @ sp.diags(d))
    hi = sla.eigsh(P, k=1, which='LA', return_eigenvectors=False, tol=1e-4)[0]
    lo = sla.eigsh(P, k=1, sigma=0, which='LM', return_eigenvectors=False, tol=1e-4)[0]
    return hi / lo

def ir_steps(P, b, solve, tol=1e-12, maxit=30):
    x = np.zeros_like(b); nA = abs(P).sum(axis=1).max(); nb = np.abs(b).max(); etas = []
    for k in range(maxit):
        r = b - P @ x; eta = np.abs(r).max() / (nA * np.abs(x).max() + nb); etas.append(eta)
        if eta <= tol: return k, etas
        s = np.abs(r).max(); x = x + s * solve(r / s)
    return None, etas

def pcg(P, b, Minv, rtol=1e-10, maxit=3000):
    x = np.zeros_like(b); r = b.copy(); z = Minv(r); p = z.copy(); rz = r @ z; n0 = np.linalg.norm(b)
    for k in range(maxit):
        Ap = P @ p; a = rz / (p @ Ap); x += a * p; r -= a * Ap
        if np.linalg.norm(r) < rtol * n0: return k + 1
        z = Minv(r); rz2 = r @ z; p = z + (rz2 / rz) * p; rz = rz2
    return None

for path in sys.argv[1:]:
    t0 = time.time(); G, b, low, info = load(path); n = G.shape[0]
    print(f'\n[{os.path.basename(path)}] {info}\n  reduced SPD system: n={n} nnz={G.nnz}')
    st = {h: exact_stats(G, h) for h in ('AMD', 'ND')}
    for h in st: print(row('grid, DC', st[h], G.nnz))
    best = min(st.values(), key=lambda s: s['F'] + s['S'])
    for lab, P in (('DC', G), ('h=1ns  (+1 fF synthetic per lowest-metal node)', (G + sp.diags(2e9 * 1e-15 * low)).tocsc()),
                   ('h=10ps (+1 fF synthetic per lowest-metal node)', (G + sp.diags(2e11 * 1e-15 * low)).tocsc())):
        k2 = cond2(P); k2s = cond2(P, True)
        s64 = factor(P, best['perm'], np.float64, 0.0); s32 = factor(P, best['perm'], np.float32, 0.0)
        x64 = s64(b); x32 = s32(b); e32 = np.linalg.norm(x32 - x64) / np.linalg.norm(x64)
        k, etas = ir_steps(P, b, s32)
        line = f'  {lab:46s} cond2 {k2:.2e} (Jacobi-scaled {k2s:.2e}) | f32 factor: first-solve rel. error {e32:.1e}, refinement steps to 1e-12: {k}'
        if lab == 'DC' or lab.startswith('h=10ps'):
            ml = pyamg.smoothed_aggregation_solver(sp.csr_matrix(P), max_coarse=200); cc = ml.cycle_complexity(); oc = ml.operator_complexity()
            Mv = ml.aspreconditioner(cycle='V'); its = pcg(P, b, lambda r: Mv @ r)
            res = []; ml.solve(b, tol=1e-10, maxiter=200, residuals=res); d = 1 / P.diagonal(); jits = pcg(P, b, lambda r: d * r)
            direct = best['F'] / 2 + best['S'] / 2; amg = (its or 0) * (cc * P.nnz + P.nnz + 5 * n)
            line += (f'\n      AMG(SA): levels {len(ml.levels)}, operator cx {oc:.2f}, cycle cx {cc:.2f}; PCG its to 1e-10: {its}; stand-alone V-cycles: {len(res)-1}; Jacobi-PCG its: {jits}'
                     f'\n      multiply-adds: Cholesky once {best["F"]/2:.2e} then {best["S"]/2:.2e} per solve | AMG-PCG {amg:.2e} per solve ({amg/(best["S"]/2):.1f}x a direct solve)')
        print(line)
    print(f'  [{time.time()-t0:.1f} s]')
