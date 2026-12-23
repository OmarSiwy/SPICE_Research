"""Degree histogram of a .pattern's A + A^T without the diagonal, and its connected components with and without the densest vertices."""
import sys
import numpy as np
import scipy.sparse as sp
from scipy.sparse.csgraph import connected_components
words = np.fromfile(sys.argv[1], "<u4")
n, nnz = int(words[0]), int(words[1])
a = sp.csc_matrix((np.ones(nnz), words[n + 3:].astype(np.int64), words[2:n + 3].astype(np.int64)), shape=(n, n))
s = (a + a.T).tocsr(); s.setdiag(0); s.eliminate_zeros()
deg = np.diff(s.indptr)
print("n", n, "max degree", deg.max(), "top", sorted(deg)[-6:])
vals, counts = np.unique(deg, return_counts=True)
print("degree histogram", dict(zip(vals.tolist()[:20], counts.tolist()[:20])))
dense = max(16, 10 * int(np.sqrt(n)))
keep = deg < dense
print("dense rows", int((~keep).sum()), "components without them", connected_components(s[keep][:, keep])[0])
