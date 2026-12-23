"""exp1: when does an f32 factor of a supply-mesh block stop being a free preconditioner, and does a cheap repair exist?
Sweeps the condition number of a k x k resistive mesh (g_rail between neighbours, pads to ground, optional alpha*C diagonal).
Counts, to 1e-10 relative residual on b = A x_true: plain iterative refinement steps; f64 GMRES iterations with an f32 sparse LU
of the mesh as right preconditioner; the same with the f32 LU taken of A + sigma*I (sigma = 1e-5 g_rail); and the same plus an
f64 rank-1 coarse correction on the constant vector (the near-null mode of a weakly grounded mesh)."""
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as spl, time, warnings
warnings.filterwarnings("ignore")
t0 = time.time()
def mesh(k, g_rail, pads, g_pad, shift):
    n = k * k; idx = lambda i, j: i * k + j
    r, c, v = [], [], []
    def cond(a, b, g): r.extend([a, b, a, b]); c.extend([a, b, b, a]); v.extend([g, g, -g, -g])
    for i in range(k):
        for j in range(k):
            if i + 1 < k: cond(idx(i, j), idx(i + 1, j), g_rail)
            if j + 1 < k: cond(idx(i, j), idx(i, j + 1), g_rail)
    A = sp.coo_matrix((v, (r, c)), shape=(n, n)).tolil()
    for (i, j) in pads: A[idx(i, j), idx(i, j)] += g_pad
    A = A.tocsc() + shift * sp.identity(n, format="csc")
    return A
def gmres_count(A, Minv, b, tol=1e-10, maxit=80):
    n = len(b); beta = np.linalg.norm(b); V = np.zeros((n, maxit + 1)); H = np.zeros((maxit + 1, maxit)); Z = np.zeros((n, maxit))
    V[:, 0] = b / beta
    for m in range(maxit):
        Z[:, m] = Minv(V[:, m]); w = A @ Z[:, m]
        for i in range(m + 1): H[i, m] = V[:, i] @ w; w -= H[i, m] * V[:, i]
        for i in range(m + 1): h = V[:, i] @ w; H[i, m] += h; w -= h * V[:, i]
        H[m + 1, m] = np.linalg.norm(w)
        if H[m + 1, m] > 0: V[:, m + 1] = w / H[m + 1, m]
        e = np.zeros(m + 2); e[0] = beta
        y = np.linalg.lstsq(H[:m + 2, :m + 1], e, rcond=None)[0]
        x = Z[:, :m + 1] @ y; res = np.linalg.norm(b - A @ x) / beta
        if res < tol: return m + 1, res
    return maxit, res
def ir_count(A, Minv, b, tol=1e-10, maxit=60):
    x = np.zeros_like(b); bn = np.linalg.norm(b)
    for it in range(1, maxit + 1):
        r = b - A @ x; x = x + Minv(r); res = np.linalg.norm(b - A @ x) / bn
        if res < tol: return it, res
        if not np.isfinite(res) or res > 1e6: return -it, res
    return -maxit, res
k = 48; n = k * k; rng = np.random.default_rng(1); w = np.ones(n)
x_true = 1.0 + 0.05 * rng.standard_normal(n)        # a 1 V rail with IR-drop-sized variation: b = A x_true is attainable
grid8 = [(i, j) for i in range(0, k, 8) for j in range(0, k, 8)]
cases = [("round-2 synthetic: pads pitch 8, g_pad 50, alpha*C 4e-3", grid8, 50.0, 4e-3),
         ("pads pitch 8, DC", grid8, 50.0, 0.0),
         ("4 corner pads 1 S, DC", [(0, 0), (0, k - 1), (k - 1, 0), (k - 1, k - 1)], 1.0, 0.0),
         ("1 pad 1e-2 S", [(0, 0)], 1e-2, 0.0), ("1 pad 1e-4 S", [(0, 0)], 1e-4, 0.0), ("1 pad 1e-5 S", [(0, 0)], 1e-5, 0.0),
         ("1 pad 1e-6 S", [(0, 0)], 1e-6, 0.0), ("1 pad 1e-8 S", [(0, 0)], 1e-8, 0.0), ("1 pad 1e-10 S", [(0, 0)], 1e-10, 0.0)]
print(f"n = {n}, g_rail = 5 S, f32 unit roundoff 6.0e-08, target relative residual 1e-10, b = A x_true")
print("case | kappa2 | kappa*u_s | IR steps (neg = failed) | GMRES its, plain f32 LU | GMRES its, shifted f32 LU | GMRES its, shifted f32 LU + f64 constant-vector deflation")
for name, pads, gp, sh in cases:
    A = mesh(k, 5.0, pads, gp, sh); ev = np.linalg.eigvalsh(A.toarray()); kap = ev[-1] / ev[0]; b = A @ x_true
    try:
        lu = spl.splu(A.astype(np.float32), permc_spec="MMD_AT_PLUS_A")
        M0 = lambda r: lu.solve(r.astype(np.float32)).astype(np.float64)
        ir, _ = ir_count(A, M0, b); g0, r0 = gmres_count(A, M0, b); s0 = f"{g0} ({r0:.0e})"
    except RuntimeError as e:
        ir, s0 = "n/a", "f32 LU singular"
    lus = spl.splu((A + 5e-5 * sp.identity(n, format="csc")).astype(np.float32), permc_spec="MMD_AT_PLUS_A")
    M1 = lambda r: lus.solve(r.astype(np.float32)).astype(np.float64)
    g1, r1 = gmres_count(A, M1, b)
    Aw = A @ w; wAw = w @ Aw
    def M2(r):
        z = w * ((w @ r) / wAw); x = z + M1(r - A @ z)
        return x + w * ((w @ (r - A @ x)) / wAw)
    g2, r2 = gmres_count(A, M2, b)
    print(f"{name} | {kap:.2e} | {kap*6e-8:.1e} | {ir} | {s0} | {g1} ({r1:.0e}) | {g2} ({r2:.0e})")
print(f"run time {time.time()-t0:.1f} s")
