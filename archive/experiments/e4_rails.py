"""E4: rail-torn block preconditioner on a synthetic post-layout-shaped Jacobian A = G + alpha*C.
Structure: nx*ny cells; each cell = linearised inverter (PMOS to a VDD-mesh node, NMOS to a GND-mesh node),
its output drives the next cell's gate through an RC ladder; optional coupling caps between neighbouring nets.
G-set = the two supply meshes (linear, constant per step size); L-set = everything else.
Measures: LU fill/flops of the full matrix vs the L block; GMRES iterations with
M = [[A_LL, 0],[A_GL, P_GG]], P_GG = rail matrix WITHOUT device stamps (constant per step-size rung).
Also: a factor built at alpha' used as preconditioner at alpha (step-size rung reuse).
Run: python3 -I e4_rails.py
"""
import sys, time
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla

def build(nx, ny, g_rail=5.0, pad_pitch=8, g_pad=50.0, nseg=4, p_cc=0.3, f_sw=0.15, alpha=2e11, seed=0, dev_scale=1.0):
    rng = np.random.default_rng(seed)
    nc = nx * ny
    per = 3 + nseg                      # r, s, o, w1..w_nseg  (w_nseg is the gate of the next cell)
    def R(c): return c * per
    def S(c): return c * per + 1
    def O(c): return c * per + 2
    def W(c, k): return c * per + 3 + k
    n = nc * per + 1                    # +1: gate node of cell 0
    G0 = n - 1
    rows, cols, vals = [], [], []
    lin_rail_r, lin_rail_c, lin_rail_v = [], [], []
    def add(i, j, v, rail_lin=False):
        rows.append(i); cols.append(j); vals.append(v)
        if rail_lin: lin_rail_r.append(i); lin_rail_c.append(j); lin_rail_v.append(v)
    def cond(i, j, g, rail_lin=False):
        add(i, i, g, rail_lin); add(j, j, g, rail_lin); add(i, j, -g, rail_lin); add(j, i, -g, rail_lin)
    order = []                           # serpentine order of cells
    for j in range(ny):
        row = [j * nx + i for i in range(nx)]
        order += row if j % 2 == 0 else row[::-1]
    c_w, c_g, c_c, c_dec = 0.5e-15, 0.5e-15, 0.3e-15, 20e-15
    g_w = 1 / 50.0
    for j in range(ny):
        for i in range(nx):
            c = j * nx + i
            for f_ in (R, S):
                if i + 1 < nx: cond(f_(c), f_(c + 1), g_rail, True)
                if j + 1 < ny: cond(f_(c), f_(c + nx), g_rail, True)
                add(f_(c), f_(c), alpha * c_dec, True)
                if i % pad_pitch == 0 and j % pad_pitch == 0: add(f_(c), f_(c), g_pad, True)
    gate = {order[0]: G0}
    for a, b in zip(order[:-1], order[1:]): gate[b] = W(a, nseg - 1)
    add(G0, G0, 1e-2)                    # driver of the first gate
    add(G0, G0, alpha * c_g)
    state = rng.random(nc)
    for c in range(nc):
        g = gate[c]; r, s, o = R(c), S(c), O(c)
        if state[c] < f_sw: gmp, gdp, gmn, gdn = 1e-3, 5e-5, 1e-3, 5e-5          # switching: both saturated
        elif state[c] < f_sw + (1 - f_sw) / 2: gmp, gdp, gmn, gdn = 1e-4, 1e-3, 0.0, 1e-9   # output high
        else: gmp, gdp, gmn, gdn = 0.0, 1e-9, 1e-4, 1e-3                                    # output low
        gmp, gdp, gmn, gdn = [dev_scale * v for v in (gmp, gdp, gmn, gdn)]
        # PMOS source r, drain o : i = gmp (v_r - v_g) + gdp (v_r - v_o), flows r -> o
        add(o, r, -(gmp + gdp)); add(o, g, gmp); add(o, o, gdp)
        add(r, r, gmp + gdp); add(r, g, -gmp); add(r, o, -gdp)
        # NMOS drain o, source s : i = gmn (v_g - v_s) + gdn (v_o - v_s), flows o -> s
        add(o, g, gmn); add(o, s, -(gmn + gdn)); add(o, o, gdn)
        add(s, g, -gmn); add(s, s, gmn + gdn); add(s, o, -gdn)
        cond(g, r, alpha * c_g); cond(g, s, alpha * c_g); cond(g, o, alpha * 0.3 * c_g)
        prev = o
        for k in range(nseg):
            cond(prev, W(c, k), g_w); add(W(c, k), W(c, k), alpha * c_w); prev = W(c, k)
        add(o, o, alpha * c_w)
    for j in range(ny):
        for i in range(nx):
            c = j * nx + i
            for c2 in ([c + 1] if i + 1 < nx else []) + ([c + nx] if j + 1 < ny else []):
                if rng.random() < p_cc:
                    k = int(rng.integers(nseg)); cond(W(c, k), W(c2, k), alpha * c_c)
    A = sp.csc_matrix((vals, (rows, cols)), shape=(n, n))
    Plin = sp.csc_matrix((lin_rail_v, (lin_rail_r, lin_rail_c)), shape=(n, n))
    isG = np.zeros(n, bool)
    for c in range(nc): isG[R(c)] = True; isG[S(c)] = True
    return A, Plin, isG

def lu_stats(A):
    lu = sla.splu(A.tocsc(), permc_spec='COLAMD')
    Lc = np.diff(lu.L.tocsc().indptr); Ur = np.diff(lu.U.tocsr().indptr)
    flops = float(np.sum((Lc - 1.0) * (Ur - 1.0)))
    return lu, lu.L.nnz + lu.U.nnz, flops

def gmres_count(A, b, Minv, rtol=1e-10):
    cnt = [0]
    def cb(_): cnt[0] += 1
    x, info = sla.gmres(A, b, M=Minv, rtol=rtol, atol=0.0, restart=300, maxiter=3, callback=cb, callback_type='pr_norm')
    return cnt[0], np.linalg.norm(A @ x - b) / np.linalg.norm(b)

def experiment(nx, ny, label, **kw):
    A, Plin, isG = build(nx, ny, **kw)
    n = A.shape[0]; iG = np.where(isG)[0]; iL = np.where(~isG)[0]
    ALL = A[iL][:, iL].tocsc(); AGG = A[iG][:, iG].tocsc(); AGL = A[iG][:, iL].tocsr(); ALG = A[iL][:, iG].tocsr()
    PGG = Plin[iG][:, iG].tocsc()
    t0 = time.time(); lu_full, s_full, f_full = lu_stats(A); t_full = time.time() - t0
    t0 = time.time(); lu_L, s_L, f_L = lu_stats(ALL); t_L = time.time() - t0
    lu_G, s_G, f_G = lu_stats(PGG)
    print(f'\n[{label}] n={n} (rail nodes {len(iG)}, other {len(iL)}), nnz(A)={A.nnz}')
    print(f'  full LU  (COLAMD): nnz(L+U)={s_full:9d}  mult-adds F={f_full:.3e}  F/n={f_full/n:8.0f}  F/nnz(L+U)={f_full/s_full:6.1f}  [{t_full*1e3:.0f} ms SuperLU]')
    print(f'  L-block  LU      : nnz(L+U)={s_L:9d}  mult-adds F={f_L:.3e}  F/n={f_L/len(iL):8.0f}  F/nnz(L+U)={f_L/s_L:6.1f}  [{t_L*1e3:.0f} ms]')
    print(f'  rail LU (const.) : nnz(L+U)={s_G:9d}  mult-adds F={f_G:.3e}  (factored once per step-size rung)')
    rng = np.random.default_rng(1); b = rng.standard_normal(n)
    def Minv_lower(v):
        y = np.empty(n); yL = lu_L.solve(v[iL]); y[iL] = yL; y[iG] = lu_G.solve(v[iG] - AGL @ yL); return y
    def Minv_jac(v):
        y = np.empty(n); y[iL] = lu_L.solve(v[iL]); y[iG] = lu_G.solve(v[iG]); return y
    for nm, mf in (('block-triangular', Minv_lower), ('block-Jacobi    ', Minv_jac)):
        for rtol in (1e-6, 1e-10):
            g, res = gmres_count(A, b, sla.LinearOperator((n, n), matvec=mf), rtol)
            cost = f_L + g * (s_L + s_G + A.nnz)
            print(f'  GMRES {nm} rtol={rtol:.0e}: {g:3d} its (true rel.res {res:.1e}); cost model F_L + g(S_L+S_G+nnz A) = {cost:.3e} mult-adds '
                  f'-> {(f_full + s_full)/cost:5.1f}x fewer than full refactor+solve')
    # Gauss-Seidel coupling strength (spectral radius estimate by power iteration on rail error propagation)
    v = rng.standard_normal(len(iG))
    for _ in range(60):
        w = lu_G.solve(AGL @ lu_L.solve(ALG @ v)); nv = np.linalg.norm(w); v = w / nv
    print(f'  coupling strength rho(P_GG^-1 A_GL A_LL^-1 A_LG) ~ {nv:.3f}')
    return A, isG

A, isG = experiment(40, 40, 'base 40x40, coupling caps p=0.3')
experiment(40, 40, 'no coupling caps', p_cc=0.0)
experiment(40, 40, 'weak rails (g_rail 0.5 S, pads/16)', g_rail=0.5, pad_pitch=16)
experiment(40, 40, 'very weak rails (g_rail 0.05 S, pads/16)', g_rail=0.05, pad_pitch=16)
experiment(40, 40, 'all cells switching', f_sw=1.0)
experiment(40, 40, 'large step (alpha/100: h=0.5 ns)', alpha=2e9)
experiment(70, 70, 'bigger 70x70')

# ---- step-size rung reuse: factor at alpha', solve at alpha ----
print('\n[rung reuse] full matrix A(alpha)=G+alpha C preconditioned by the exact LU of A(alpha\'): GMRES its to 1e-10 (40x40 base)')
import numpy as np
alpha = 2e11
A0, _, _ = build(40, 40, alpha=alpha); n = A0.shape[0]; b = np.random.default_rng(2).standard_normal(n)
for ratio in (1.09, 1.19, 1.41, 2.0, 4.0, 16.0):
    for inv in (False, True):
        ap = alpha / ratio if inv else alpha * ratio
        Ap, _, _ = build(40, 40, alpha=ap)
        lu = sla.splu(Ap.tocsc(), permc_spec='COLAMD')
        g, res = gmres_count(A0, b, sla.LinearOperator((n, n), matvec=lu.solve), 1e-10)
        g6, _ = gmres_count(A0, b, sla.LinearOperator((n, n), matvec=lu.solve), 1e-6)
        print(f'   alpha\'/alpha = {ap/alpha:6.3f}: {g6:3d} its to 1e-6, {g:3d} its to 1e-10 (rel.res {res:.1e})')
# ---- device-state change with a stale factor (same alpha): how many GMRES its if a fraction of cells changed state
print('\n[stale device stamps] factor built at one logic state, solve after a fraction of cells changed state (same alpha)')
lu0 = sla.splu(A0.tocsc(), permc_spec='COLAMD')
for frac in (0.01, 0.05, 0.2, 1.0):
    rng = np.random.default_rng(5)
    A1, _, _ = build(40, 40, alpha=alpha, seed=0)
    A2, _, _ = build(40, 40, alpha=alpha, seed=7)
    # blend: take rows of changed cells from A2 (different random logic state)
    per = 7; nc = 1600; ch = rng.random(nc) < frac
    mask = np.zeros(n, bool)
    for c in np.where(ch)[0]: mask[c * per: c * per + per] = True
    D = sp.diags(mask.astype(float)); A_mix = (sp.identity(n) - D) @ A1 + D @ A2
    g, res = gmres_count(A_mix.tocsc(), b, sla.LinearOperator((n, n), matvec=lu0.solve), 1e-10)
    print(f'   {frac*100:5.1f}% of cells changed: {g:3d} GMRES its to 1e-10 (rel.res {res:.1e})')
