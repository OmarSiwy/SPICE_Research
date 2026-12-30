"""The pencils a dumping program printed ("PENCIL n", then "row column a b", then "END"), and their blocks: rows matched to
columns, then the strong components. `load(file)` gives a list of (A, B); `blocks(A, B)` the parts of more than one unknown and the lone roots."""
import numpy as np, scipy.sparse as sp, scipy.sparse.csgraph as cg

def load(path):
    out = []; text = open(path).read().split("PENCIL ")[1:]
    for part in text:
        head, _, rest = part.partition("\n"); n = int(head); rows = rest.split("END")[0].split()
        v = np.array(rows, float).reshape(-1, 4); i, j = v[:, 0].astype(int), v[:, 1].astype(int)
        out.append((sp.csc_matrix((v[:, 2], (i, j)), (n, n)), sp.csc_matrix((v[:, 3], (i, j)), (n, n))))
    return out

def blocks(A, B):
    P = ((abs(A) > 0).astype(int) + (abs(B) > 0).astype(int)).tocsr(); P.data[:] = 1
    row_of = cg.maximum_bipartite_matching(P, "row")  # row matched to each column
    if (row_of < 0).any(): return None, None
    A = A.tocsr()[row_of]; B = B.tocsr()[row_of]; P = P[row_of]
    count, label = cg.connected_components(P, connection="strong"); big = []; lone = []
    for k in range(count):
        at = np.flatnonzero(label == k)
        a, b = A[at][:, at], B[at][:, at]
        if len(at) == 1:
            if b.nnz and b[0, 0] != 0: lone.append(-a[0, 0] / b[0, 0])
        else: big.append((a.tocsc(), b.tocsc()))
    return big, lone
