"""pymetis nested dissection on a path: the elimination tree's height and the leaves' layout."""
import numpy as np, pymetis
for n in (100, 120, 121, 240, 1000):
    xadj = [0]; adj = []
    for v in range(n):
        if v > 0: adj.append(v - 1)
        if v + 1 < n: adj.append(v + 1)
        xadj.append(len(adj))
    perm, iperm = pymetis.nested_dissection(adjacency=pymetis.CSRAdjacency(xadj, adj))
    perm = np.asarray(perm); step = np.empty(n, int); step[perm] = np.arange(n)
    # etree of a path: parent of v is the later-eliminated neighbour among those eliminated after v reachable... compute by elimination
    import scipy.sparse as sp
    print(n, "first 20 eliminated:", perm[:20].tolist())
