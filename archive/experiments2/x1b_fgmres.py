"""Flexible GMRES (right preconditioned, modified Gram-Schmidt), shared by the x-scripts."""
import numpy as np

def fgmres(Aop, b, Minv, rtol=1e-10, m=80):
    n = b.size; V = np.zeros((m + 1, n)); Z = np.zeros((m, n)); H = np.zeros((m + 1, m))
    beta = np.linalg.norm(b); V[0] = b / beta
    for j in range(m):
        Z[j] = Minv(V[j]); w = Aop(Z[j])
        for i in range(j + 1):
            H[i, j] = V[i] @ w; w -= H[i, j] * V[i]
        H[j + 1, j] = np.linalg.norm(w); V[j + 1] = w / H[j + 1, j]
        e1 = np.zeros(j + 2); e1[0] = beta
        y, *_ = np.linalg.lstsq(H[:j + 2, :j + 1], e1, rcond=None)
        r = np.linalg.norm(H[:j + 2, :j + 1] @ y - e1) / beta
        if r < rtol: break
    x = Z[:j + 1].T @ y
    return x, j + 1, np.linalg.norm(Aop(x) - b) / beta

