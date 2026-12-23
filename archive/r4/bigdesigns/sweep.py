"""Step-size sweep of the torn Krylov variants on one cached design (or an ESpice replica deck):
  B1  exact cell block + mesh factor                         (round 2)
  N2  cell block with coupling capacitors lumped to ground
  N3  cell block with coupling AND gate capacitors lumped: the block is then one-way (gate -> channel), so it is
      block triangular by strongly connected components (channel-connected stages); factor = sum of small blocks
Outer solver: FGMRES on the exact A to 1e-10. Counts only.
Run: python3 -I sweep.py <cache name | replica:<family>> <full_cost> <alpha> [<alpha> ...]
"""
import sys, os, pickle
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
HERE = os.path.dirname(os.path.abspath(__file__))
name = sys.argv[1]; full = float(sys.argv[2]); alphas = [float(a) for a in sys.argv[3:] if a[0].isdigit()]; n3only = 'n3only' in sys.argv
if name.startswith('replica:'):
    import cal_espice; M = cal_espice.build(name.split(':')[1], 10000)
else: M = pickle.load(open(f'{HERE}/cache_{name}.pkl', 'rb'))
t0 = time.time(); isG = M['isG']; iG = np.where(isG)[0]; iL = np.where(~isG)[0]; n = isG.size
lump = lambda C: sp.diags(C.diagonal())
st = None
for alpha in alphas:
    A = A_of(M, alpha); ALL = A[iL][:, iL].tocsc(); AGL = A[iG][:, iL].tocsr()
    PGG = (M['Glin'] + alpha * (M['Cgnd'] + M['Ccc']))[iG][:, iG].tocsc()
    A2 = (A - alpha * (M['Ccc'] - lump(M['Ccc'])))[iL][:, iL].tocsc()
    A3 = (A - alpha * (M['Ccc'] - lump(M['Ccc'])) - alpha * (M['Cgate'] - lump(M['Cgate'])))[iL][:, iL].tocsc(); A3.eliminate_zeros()
    if st is None:
        skip = dict(F=1e99, S=0, how='-')
        sL = skip if n3only else min((exact_stats(ALL, h) for h in ('AMD', 'ND')), key=lambda s: s['F'] + s['S'])
        s2 = skip if n3only else min((exact_stats(A2, h) for h in ('AMD', 'ND')), key=lambda s: s['F'] + s['S'])
        sG = exact_stats(PGG, 'AMD')
        nc, lab = csg.connected_components(A3, directed=True, connection='strong'); sz = np.bincount(lab)
        co = A3.tocoo(); same = lab[co.row] == lab[co.col]
        BD = sp.coo_matrix((co.data[same], (co.row[same], co.col[same])), shape=A3.shape).tocsc(); off = int((~same).sum())
        s3 = exact_stats(BD, 'AMD'); st = 1
        print(f'[{name}] n={n} mesh={iG.size} nnz(A)={A.nnz}  full best refactor+solve = {full:.3e}')
        print(f'  B1 cell block: {sL["how"]} F={sL["F"]:.3e} S={sL["S"]}  | N2: {s2["how"]} F={s2["F"]:.3e} S={s2["S"]} | mesh: F={sG["F"]:.2e} S={sG["S"]}')
        print(f'  N3 one-way block: {nc} strongly connected blocks, largest {sz.max()}, median {int(np.median(sz))}, 99th pct {int(np.percentile(sz, 99))}; '
              f'sum of block factors F={s3["F"]:.3e} S={s3["S"]} widest={s3["wmax"]} depth-in-block={s3["depth"]}; off-block entries {off}')
    solveG = factor(PGG, sG['perm']); Aop = lambda v: A @ v
    rng = np.random.default_rng(1); bs = [rng.standard_normal(n) for _ in range(2)]
    def mk(solveL):
        def Minv(v):
            y = np.empty(n); yL = solveL(v[iL]); y[iL] = yL; y[iG] = solveG(v[iG] - AGL @ yL); return y
        return Minv
    def restarted(solveL, m=30, maxit=600):
        b = bs[0]; x = np.zeros(n); tot = 0; b0 = np.linalg.norm(b); Minv = mk(solveL)
        while tot < maxit:
            r = b - A @ x; rn = np.linalg.norm(r) / b0
            if rn < 1e-10: break
            dx, g, _, h = fgmres(Aop, r, Minv, rtol=1e-10 / rn, m=m); x += dx; tot += g
        return tot
    def run(solveL, m=120):
        Minv = mk(solveL); g6, g10 = [], []
        for b in bs:
            x, g, r, h = fgmres(Aop, b, Minv, m=m); g6.append(its_to(h, 1e-6) or 999); g10.append(g if h[-1] < 1e-10 else 999)
        return int(np.median(g6)), int(np.median(g10))
    out = [f'  h={2/alpha:.1e}s (alpha={alpha:.0e}):']
    if sL['F'] < 4e8:
        g6, g = run(factor(ALL, sL['perm'])); c = sL['F'] + g * (sL['S'] + sG['S'] + A.nnz) + g * g * n; out.append(f'B1 its {g6}/{g} cost+orth {c:.2e} ({full/c:.1f}x)')
    if s2['F'] < 1e9:
        g6, g = run(factor(A2, s2['perm'])); c = s2['F'] + g * (s2['S'] + sG['S'] + A.nnz) + g * g * n; out.append(f'| N2 its {g6}/{g} cost+orth {c:.2e} ({full/c:.1f}x)')
    lu3 = sla.splu(A3, permc_spec='COLAMD'); g6, g = run(lambda v: lu3.solve(v))
    per = s3['S'] + off + sG['S'] + A.nnz; c = s3['F'] + g * per + g * g * n; gr = restarted(lambda v: lu3.solve(v)); cr = s3['F'] + gr * per + gr * 30 * n
    out.append(f'| N3 its {g6}/{g} cost+orth {c:.2e} ({full/c:.1f}x); restarted(30): {gr} its, cost+orth {cr:.2e} ({full/cr:.1f}x) [SuperLU L+U of the one-way block: {lu3.L.nnz + lu3.U.nnz}]')
    print(' '.join(out))
print(f'[{time.time()-t0:.1f} s]')
