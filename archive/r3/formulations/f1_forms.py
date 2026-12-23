"""F1: the SAME circuits assembled under nodal (NA, inductors as companions), MNA and sparse tableau (STA),
plus fundamental-loop analysis on the rail mesh alone. For each: unknowns, nnz, and under the best of three orderings
(COLAMD + partial pivoting, minimum degree on A+A^T, METIS nested dissection) the fill nnz(L+U), factor multiply-adds F,
factor critical path, triangular-solve level depth, and the 1-norm condition estimate raw and after Ruiz equilibration.
Circuits: (a) the round-1 synthetic post-layout family (rails.py) rebuilt as an ELEMENT LIST (checked equal to rails.build),
(b) the same with package R+L on every pad and R+L wire segments (RLC extraction), (c) a chain of N shared-example stages.
All matrices are the transient Jacobian G + alpha C at one linearisation point.  Run: python3 -I f1_forms.py [nx]
"""
import sys, os, time
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(1, '/home/claude/work/experiments2')
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sla, scipy.sparse.csgraph as csg
from common import lu_stats, cond1, ruiz, nd_perm, solver
import functools
print = functools.partial(print, flush=True)
GND = -1

# ---------------------------------------------------------------- element lists
def rails_elems(nx, ny, g_rail=5.0, pad_pitch=8, g_pad=50.0, nseg=4, p_cc=0.3, f_sw=0.15, alpha=2e11, seed=0,
                pkgL=None, wireL=None):
    """mirror of rails.build, emitting elements. kinds: ('G',a,b,g) ('VCCS',a,b,c,d,gm) ('L',a,b,z) ('V',a,b).
    pkgL: package inductance per pad (H) in series with 1/g_pad to an ideal supply node; wireL: inductance per wire segment."""
    rng = np.random.default_rng(seed); nc = nx * ny; per = 3 + nseg
    R = lambda c: c * per; S = lambda c: c * per + 1; O = lambda c: c * per + 2; W = lambda c, k: c * per + 3 + k
    n = nc * per + 1; G0 = n - 1; E = []
    order = []
    for j in range(ny):
        row = [j * nx + i for i in range(nx)]; order += row if j % 2 == 0 else row[::-1]
    c_w, c_g, c_c, c_dec = 0.5e-15, 0.5e-15, 0.3e-15, 20e-15; g_w = 1 / 50.0
    sup = None
    if pkgL is not None: sup = (n, n + 1); n += 2; E += [('V', sup[0], GND), ('V', sup[1], GND)]
    for j in range(ny):
        for i in range(nx):
            c = j * nx + i
            for fi, f_ in enumerate((R, S)):
                if i + 1 < nx: E.append(('G', f_(c), f_(c + 1), g_rail))
                if j + 1 < ny: E.append(('G', f_(c), f_(c + nx), g_rail))
                E.append(('G', f_(c), GND, alpha * c_dec))
                if i % pad_pitch == 0 and j % pad_pitch == 0:
                    if pkgL is None: E.append(('G', f_(c), GND, g_pad))
                    else: E.append(('L', f_(c), sup[fi], 1 / g_pad + alpha * pkgL))
    gate = {order[0]: G0}
    for a, b in zip(order[:-1], order[1:]): gate[b] = W(a, nseg - 1)
    E.append(('G', G0, GND, 1e-2)); E.append(('G', G0, GND, alpha * c_g))
    state = rng.random(nc)
    for c in range(nc):
        g = gate[c]; r, s, o = R(c), S(c), O(c)
        if state[c] < f_sw: gmp, gdp, gmn, gdn = 1e-3, 5e-5, 1e-3, 5e-5
        elif state[c] < f_sw + (1 - f_sw) / 2: gmp, gdp, gmn, gdn = 1e-4, 1e-3, 0.0, 1e-9
        else: gmp, gdp, gmn, gdn = 0.0, 1e-9, 1e-4, 1e-3
        E.append(('VCCS', r, o, r, g, gmp)); E.append(('G', r, o, gdp))
        E.append(('VCCS', o, s, g, s, gmn)); E.append(('G', o, s, gdn))
        E.append(('G', g, r, alpha * c_g)); E.append(('G', g, s, alpha * c_g)); E.append(('G', g, o, alpha * 0.3 * c_g))
        prev = o
        for k in range(nseg):
            if wireL is None: E.append(('G', prev, W(c, k), g_w))
            else: E.append(('L', prev, W(c, k), 1 / g_w + alpha * wireL))
            E.append(('G', W(c, k), GND, alpha * c_w)); prev = W(c, k)
        E.append(('G', o, GND, alpha * c_w))
    for j in range(ny):
        for i in range(nx):
            c = j * nx + i
            for c2 in ([c + 1] if i + 1 < nx else []) + ([c + nx] if j + 1 < ny else []):
                if rng.random() < p_cc:
                    k = int(rng.integers(nseg)); E.append(('G', W(c, k), W(c2, k), alpha * c_c))
    return n, E


def cascade_elems(N, alpha=1e6):
    """N shared-example stages linearised at the reference operating point; stage k+1's gate is stage k's 'out';
    VDD reaches each stage through a resistive rail (0.5 ohm per tap) fed from an ideal source at tap 0."""
    gm, gds, gF, bf = 1.179620e-3, 12.5e-6, 220.470e-3, 100.0
    RD, RE, RL, Rs, L, C = 4e3, 1e3, 1e3, 10.0, 1e-3, 128.640e-9
    # nodes per stage: d, e, out, vddtap ; plus global: g0 (first gate), vsrc (ideal VDD), vin node
    D = lambda k: 4 * k; Ee = lambda k: 4 * k + 1; Out = lambda k: 4 * k + 2; Vt = lambda k: 4 * k + 3
    n = 4 * N + 2; g0 = 4 * N; vsrc = 4 * N + 1; E = [('V', g0, GND), ('V', vsrc, GND)]
    for k in range(N):
        g = g0 if k == 0 else Out(k - 1)
        E.append(('G', Vt(k), Vt(k - 1) if k else vsrc, 2.0))
        E.append(('G', Vt(k), D(k), 1 / RD))
        E.append(('VCCS', D(k), GND, g, GND, gm)); E.append(('G', D(k), GND, gds))          # M1
        E.append(('G', D(k), Ee(k), gF / bf)); E.append(('VCCS', Vt(k), Ee(k), D(k), Ee(k), gF))  # Q1 (forward active)
        E.append(('G', Ee(k), GND, 1 / RE))
        E.append(('L', Ee(k), Out(k), Rs + alpha * L))
        E.append(('G', Out(k), GND, alpha * C)); E.append(('G', Out(k), GND, 1 / RL))
    return n, E

# ---------------------------------------------------------------- assemblers
def assemble(n, E, form):
    """returns csc matrix. NA: source nodes eliminated, L as conductance 1/z. MNA: + one current per L and V.
    STA: unknowns [i_b, v_b, e_n]; rows [KCL (n), KVL (b), branch law (b)]."""
    r, c, v = [], [], []
    def add(i, j, x):
        if i != GND and j != GND: r.append(i); c.append(j); v.append(x)
    if form in ('NA', 'MNA'):
        extra = n; src = set()
        for e in E:
            k = e[0]
            if k == 'G' or (k == 'L' and form == 'NA'):
                a, b, g = e[1], e[2], (e[3] if k == 'G' else 1 / e[3])
                add(a, a, g); add(b, b, g); add(a, b, -g); add(b, a, -g)
            elif k == 'VCCS':
                a, b, cc, d, gm = e[1:]
                add(a, cc, gm); add(a, d, -gm); add(b, cc, -gm); add(b, d, gm)
            elif k == 'L':
                a, b, z = e[1:]; i = extra; extra += 1
                add(a, i, 1.0); add(b, i, -1.0); add(i, a, 1.0); add(i, b, -1.0); add(i, i, -z)
            elif k == 'V':
                a, b = e[1:]
                if form == 'NA': src.add(a)
                else:
                    i = extra; extra += 1
                    add(a, i, 1.0); add(b, i, -1.0); add(i, a, 1.0); add(i, b, -1.0)
        A = sp.csc_matrix((v, (r, c)), shape=(extra, extra))
        if form == 'NA' and src:
            keep = np.array([i for i in range(n) if i not in src]); A = A[keep][:, keep].tocsc()
        return A
    b = len(E); I0, V0, E0 = 0, b, 2 * b; KCL, KVL, BR = 0, n, n + b
    for k, e in enumerate(E):
        a, bb = e[1], e[2]
        # KCL: branch current leaves a, enters bb
        if a != GND: r.append(KCL + a); c.append(I0 + k); v.append(1.0)
        if bb != GND: r.append(KCL + bb); c.append(I0 + k); v.append(-1.0)
        # KVL: v_k - (e_a - e_b) = 0
        r.append(KVL + k); c.append(V0 + k); v.append(1.0)
        if a != GND: r.append(KVL + k); c.append(E0 + a); v.append(-1.0)
        if bb != GND: r.append(KVL + k); c.append(E0 + bb); v.append(1.0)
        if e[0] == 'G': r += [BR + k, BR + k]; c += [I0 + k, V0 + k]; v += [1.0, -e[3]]
        elif e[0] == 'L': r += [BR + k, BR + k]; c += [V0 + k, I0 + k]; v += [1.0, -e[3]]
        elif e[0] == 'V': r.append(BR + k); c.append(V0 + k); v.append(1.0)
        elif e[0] == 'VCCS':
            cc, d, gm = e[3], e[4], e[5]
            r.append(BR + k); c.append(I0 + k); v.append(1.0)
            if cc != GND: r.append(BR + k); c.append(E0 + cc); v.append(-gm)
            if d != GND: r.append(BR + k); c.append(E0 + d); v.append(gm)
    return sp.csc_matrix((v, (r, c)), shape=(2 * b + n, 2 * b + n))


def best_stats(A, label, with_cond=True):
    """try three orderings; structural zero diagonals are first moved by a maximum transversal; threshold pivoting 1e-3 guards."""
    A = sp.csc_matrix(A); n = A.shape[0]; out = []
    zero_diag = (A.diagonal() == 0).any()
    Ap = A
    if zero_diag:
        pr = csg.maximum_bipartite_matching(sp.csr_matrix(A), perm_type='row')   # row pr[j] goes to position j
        Ap = sp.csc_matrix(A[pr])
    for how in ('COLAMD', 'MMD', 'ND'):
        try:
            M = A if how == 'COLAMD' else Ap
            st = lu_stats(M, how, thresh=None if how == 'COLAMD' else (1e-3 if zero_diag else 0.0))
            x = np.random.default_rng(0).standard_normal(n); bb = M @ x; err = np.linalg.norm(solver(st)(bb) - x) / np.linalg.norm(x)
            st['err'] = err; st['M'] = M; out.append(st)
        except Exception as ex:
            print(f'      [{label} {how}: failed: {type(ex).__name__} {ex}]')
    best = min(out, key=lambda s: s['F'] + s['S'])
    k_raw = k_eq = float('nan')
    if with_cond:
        k_raw = cond1(best['M'], best)
        Aeq = ruiz(A)
        st2 = lu_stats(Aeq, 'COLAMD'); k_eq = cond1(Aeq, st2)
    allF = ' '.join(f'{s["how"]}:{s["F"]:.2e}/d{s["depth_f"]}' for s in out)
    print(f'  {label:26s} n={n:7d} nnz={A.nnz:8d} best={best["how"]:6s} nnz(L+U)={best["S"]:9d} F={best["F"]:.3e} '
          f'crit.path={best["depth_f"]:5d} solve depth L/U={best["dL"]}/{best["dU"]} widest={best["wmax"]:4d} '
          f'cond1 raw={k_raw:.2e} equil={k_eq:.2e} solve err={best["err"]:.1e}   [all F/crit.path: {allF}]')
    return best


def loop_form_of_mesh(nx, ny, g_rail=5.0, pad_pitch=8, g_pad=50.0, alpha=2e11, c_dec=20e-15):
    """fundamental-loop analysis of ONE rail mesh. Tree = the decap branch of every node (a star from ground: shortest loops
    possible). Links = mesh resistors and pads. Z_loop = diag(r_link) + A_l^T diag(1/g_dec) A_l ."""
    N = nx * ny; rr, cc, vv, rl = [], [], [], []; nl = 0
    for j in range(ny):
        for i in range(nx):
            c = j * nx + i
            for c2 in ([c + 1] if i + 1 < nx else []) + ([c + nx] if j + 1 < ny else []):
                rr += [c, c2]; cc += [nl, nl]; vv += [1.0, -1.0]; rl.append(1 / g_rail); nl += 1
            if i % pad_pitch == 0 and j % pad_pitch == 0:
                rr.append(c); cc.append(nl); vv.append(1.0); rl.append(1 / g_pad); nl += 1
    Al = sp.csc_matrix((vv, (rr, cc)), shape=(N, nl))
    Z = sp.diags(rl) + Al.T @ sp.diags(np.full(N, 1 / (alpha * c_dec))) @ Al
    Y = Al @ sp.diags(1 / np.array(rl)) @ Al.T + sp.diags(np.full(N, alpha * c_dec))   # nodal form of the same mesh
    return sp.csc_matrix(Y), sp.csc_matrix(Z)


if __name__ == '__main__':
    t0 = time.time(); nx = int(sys.argv[1]) if len(sys.argv) > 1 else 40
    which = sys.argv[2] if len(sys.argv) > 2 else 'all'
    if which in ('all', 'rails'):
        from rails import build
        A0, _, _ = build(nx, nx); n, E = rails_elems(nx, nx)
        A = assemble(n, E, 'NA'); d = abs(A - A0).max()
        print(f'[rails {nx}x{nx}] element list: {len(E)} branches, {n} nodes; NA from elements vs rails.build: max |diff| = {d:.1e}, nnz {A.nnz} vs {A0.nnz}')
        for form in ('NA', 'MNA', 'STA'):
            best_stats(assemble(n, E, form), f'rails {form}')
        print(f'  [{time.time()-t0:.1f} s]')
    if which in ('all', 'rlc'):
        n, E = rails_elems(nx, nx, pkgL=1e-10, wireL=1e-12)
        nL = sum(e[0] == 'L' for e in E)
        print(f'[rails-RLC {nx}x{nx}] package 0.1 nH per pad, 1 pH per wire segment: {nL} inductive branches, {len(E)} branches')
        for form in ('NA', 'MNA', 'STA'):
            best_stats(assemble(n, E, form), f'rails-RLC {form}')
        print(f'  [{time.time()-t0:.1f} s]')
    if which in ('all', 'cascade'):
        N = 2000; n, E = cascade_elems(N)
        print(f'[cascade of {N} shared-example stages, alpha = 1e6 (h = 2 us, trapezoid)] {len(E)} branches')
        for form in ('NA', 'MNA', 'STA'):
            best_stats(assemble(n, E, form), f'cascade {form}')
        print(f'  [{time.time()-t0:.1f} s]')
    if which in ('all', 'loop'):
        Y, Z = loop_form_of_mesh(nx, nx)
        print(f'[one rail mesh {nx}x{nx}: nodal vs fundamental-loop (star tree through the decaps)]')
        best_stats(Y, 'mesh nodal'); best_stats(Z, 'mesh loop')
        print(f'  [{time.time()-t0:.1f} s]')
