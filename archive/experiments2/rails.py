"""Round-1 synthetic post-layout generator (build) copied verbatim from experiments/e4_rails.py."""
import numpy as np, scipy.sparse as sp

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

