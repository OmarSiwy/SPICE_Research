"""Where does the one-way block T (N3) go wrong? Power iteration on T^-1 E (E = what N3 drops from the cell block), then a
description of the nodes that carry the dominant vector. Run: python3 -I diag_n3.py <name> [draw]"""
import sys, os, pickle, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
from run_design import assemble2, blocks, DRAWS
HERE = os.path.dirname(os.path.abspath(__file__))
name = sys.argv[1]; dr = int(sys.argv[2]) if len(sys.argv) > 2 else 0; alpha = 2e11
D = pickle.load(open(f'{HERE}/ckt_{name}.pkl', 'rb')); M = assemble2(D, *DRAWS[dr]); A, iG, iL, ALL, A2, A3, PGG = blocks(M, alpha)
E3 = (ALL - A3).tocsr(); lu = sla.splu(A3, permc_spec='COLAMD'); v = np.random.default_rng(7).standard_normal(iL.size); v /= np.linalg.norm(v); gr = []
for _ in range(40):
    v = lu.solve(E3 @ v); nv = np.linalg.norm(v); gr.append(nv); v /= nv
print(f'[{name} D{dr}] growth per step, last 6: {[round(x, 2) for x in gr[-6:]]}')
w = np.abs(v); top = np.argsort(-w)[:14]; part = (w ** 2 > 1e-4).sum()
dv = M['dev']; n = A.shape[0]
def cnt(x): return np.bincount(x[x >= 0], minlength=n)
ng, nd_, ns = cnt(dv['g']), cnt(dv['d']), cnt(dv['s'])
gmd = np.bincount(dv['d'][dv['d'] >= 0], weights=dv['gm'][dv['d'] >= 0], minlength=n)
gl = M['Glin'].diagonal(); gd = M['Gdev'].diagonal(); cgn = alpha * M['Cgnd'].diagonal(); cgt = alpha * M['Cgate'].diagonal(); ccc = alpha * M['Ccc'].diagonal(); cj = alpha * M['Cjunc'].diagonal()
print(f'  entries holding 1e-4 of the vector energy: {part}; the 14 largest:')
print('   |v|    kind  gates drains sources | diag parts: G_lin    G_dev    aC_gnd   aC_junc  aC_gate  aC_coup | sum gm into drain | T diag')
kn = {0: 'wire', 1: 'term', 2: 'cell', 3: 'mesh'}
for p in top:
    i = iL[p]
    print(f'   {w[p]:.3f} {kn[int(M["kind"][i])]:5s} {ng[i]:5d} {nd_[i]:6d} {ns[i]:7d} |           {gl[i]:9.2e} {gd[i]:9.2e} {cgn[i]:9.2e} {cj[i]:9.2e} {cgt[i]:9.2e} {ccc[i]:9.2e} | {gmd[i]:9.2e} | {A3.diagonal()[p]:9.2e}')
# stage-gain census: gm at a drain over that node's T diagonal
pos = np.full(n, -1, np.int64); pos[iL] = np.arange(iL.size); Td = np.abs(A3.diagonal()); d = dv['d']; ok = (d >= 0) & (pos[np.maximum(d, 0)] >= 0) & (dv['gm'] > 0)
gain = dv['gm'][ok] / Td[pos[d[ok]]]
print(f'  stage gain gm/T[d,d] over active devices: median {np.median(gain):.2f}, p99 {np.percentile(gain, 99):.2f}, max {gain.max():.2f}')
