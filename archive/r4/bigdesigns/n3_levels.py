"""N3 one-way block structure: number of blocks, sizes, and the longest path of the block DAG (levels of the block forward
substitution). Run: python3 -I n3_levels.py <cache name | replica:<family>> ..."""
import sys, os, pickle
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
HERE = os.path.dirname(os.path.abspath(__file__))
for arg in sys.argv[1:]:
    if arg.startswith('replica:'):
        import cal_espice; M = cal_espice.build(arg.split(':')[1], 10000); alpha = 1e12
    else: M = pickle.load(open(f'{HERE}/cache_{arg}.pkl', 'rb')); alpha = 2e11
    iL = np.where(~M['isG'])[0]; lump = lambda C: sp.diags(C.diagonal()); A = A_of(M, alpha)
    A3 = (A - alpha * (M['Ccc'] - lump(M['Ccc'])) - alpha * (M['Cgate'] - lump(M['Cgate'])))[iL][:, iL].tocsc(); A3.eliminate_zeros()
    nc, lab = csg.connected_components(A3, directed=True, connection='strong'); sz = np.bincount(lab)
    co = A3.tocoo(); m = lab[co.row] != lab[co.col]
    E = np.unique(np.stack([lab[co.col[m]], lab[co.row[m]]], 1), axis=0)          # block of the column feeds block of the row
    succ = [[] for _ in range(nc)]; indeg = np.zeros(nc, np.int64)
    for a, b in E.tolist(): succ[a].append(b); indeg[b] += 1
    lev = np.ones(nc, np.int64); q = [i for i in range(nc) if indeg[i] == 0]; done = 0; ind = indeg.tolist(); L = lev.tolist()
    while q:
        a = q.pop(); done += 1
        for b in succ[a]:
            if L[b] < L[a] + 1: L[b] = L[a] + 1
            ind[b] -= 1
            if ind[b] == 0: q.append(b)
    L = np.array(L); width = np.bincount(L)[1:]
    print(f'[{arg}] cell-block unknowns {iL.size}: {nc} blocks (largest {sz.max()}, mean {sz.mean():.1f}), block-DAG levels {L.max()} (acyclic check {done == nc}), '
          f'blocks per level: median {int(np.median(width))}, max {width.max()}; unknowns in the 10 largest blocks {int(np.sort(sz)[-10:].sum())}')
