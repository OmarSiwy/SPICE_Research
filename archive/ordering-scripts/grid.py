"""Writes the k by k five-point grid's pattern (diagonal included) in the .pattern format."""
import sys
import numpy as np
import scipy.sparse as sp
for k in map(int, sys.argv[2:]):
    n = k * k
    e = sp.diags([np.ones(k - 1), np.ones(k), np.ones(k - 1)], [-1, 0, 1])
    a = (sp.kron(sp.identity(k), e) + sp.kron(e, sp.identity(k))).tocsc()
    a.sum_duplicates(); a.sort_indices()
    with open(f"{sys.argv[1]}/grid{k}.pattern", "wb") as out:
        np.asarray([n, a.nnz], "<u4").tofile(out)
        a.indptr.astype("<u4").tofile(out)
        a.indices.astype("<u4").tofile(out)
