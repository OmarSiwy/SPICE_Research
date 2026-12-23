# Directions of GCR (as linear/held/gcr.zig stops, in f32) behind a held matrix when some unknowns are no nodes:
# a coil's current taken out exactly or kept as a row, and nodes inside a transistor. A made-up CMOS block; counts only,
# the held matrix factored whole. The numbers are in logs/count.txt.
import numpy as np, scipy.sparse as sp, scipy.sparse.linalg as sl
N = 3000                      # gates
RELTOL, VNTOL, ABSTOL = 1e-3, 1e-6, 1e-12

def block(rng, pads, inner):
    """Gates between a supply net and ground. pads: supply nets (0: ideal). inner: series nodes at drain and source."""
    t = dict(g=([], [], []), gh=([], [], []), gown=([], [], []), c=([], [], []))
    def put(k, i, j, v): t[k][0].append(i); t[k][1].append(j); t[k][2].append(v)
    def branch(ks, a, b, vals):
        for k, v in zip(ks, vals):
            if a >= 0: put(k, a, a, v)
            if b >= 0: put(k, b, b, v)
            if a >= 0 and b >= 0: put(k, a, b, -v); put(k, b, a, -v)
    n = N + pads
    fan = [int(rng.integers(max(0, i - 200), i)) if i else 0 for i in range(N)]
    W = rng.choice([1., 2., 4., 8.], 2 * N)
    on = rng.random(2 * N) < .5
    gds = np.where(on, rng.uniform(2e-5, 1e-3, 2 * N), 1e-9) * W
    gm = np.where(on, rng.uniform(0, 1e-3, 2 * N), 0) * W
    ser = 4e-3 * W
    mean, smean = gds.mean(), ser.mean()
    for i in range(N):
        rail = [-1, N + i * pads // N if pads else -1]
        for p in (0, 1):
            m, d, s = 2 * i + p, i, rail[p]
            if inner:
                di, si = n, n + 1; n += 2
                branch(('g', 'gh', 'gown'), di, d, (ser[m], smean, ser[m]))
                branch(('g', 'gh', 'gown'), si, s, (ser[m], smean, ser[m]))
                branch(('c',), di, fan[i], (.2e-15 * W[m],)); branch(('c',), si, fan[i], (.3e-15 * W[m],))
                d, s = di, si
            branch(('g', 'gh', 'gown'), d, s, (gds[m], mean, mean))
            f = fan[i]
            put('g', d, f, gm[m])
            if s >= 0: put('g', s, f, -gm[m])
            if s >= 0: put('g', s, s, gm[m]); put('g', d, s, -gm[m])
            branch(('c',), f, i, (.3e-15 * W[m],)); branch(('c',), f, -1, (.8e-15 * W[m],))
        branch(('c',), i, int(rng.integers(0, N)), (.5e-15,)) if i > 5 else None
        branch(('c',), i, -1, (2e-15,))
    for p in range(pads):
        branch(('c',), N + p, -1, (20e-12 / pads,))
        if p: branch(('g', 'gh', 'gown'), N + p, N + p - 1, (2., 2., 2.))
    m = lambda k: sp.csc_matrix((t[k][2], (t[k][0], t[k][1])), shape=(n, n))
    return n, m('g'), m('gh'), m('gown'), m('c')

def gcr(A, solve, rhs, tol, T):
    d = np.abs(A.diagonal()); unit = d * tol
    As = sp.csr_matrix(sp.diags(1 / unit) @ A).astype(T)
    r = (rhs / unit).astype(T); D, Q, R, al = [], [], [], []; reach = 1.; sizes = []
    for k in range(100):
        z = solve(r.astype(float) * unit).astype(T)
        size = float(np.max(np.abs(z) / tol)); sizes.append(size)
        if k in (1, 2):
            w = np.linalg.solve(np.array([[R[j][i] if i <= j else 0 for j in range(k)] for i in range(k)]), al)
            reach = max(reach, float(np.max(np.abs(sum(a * b for a, b in zip(w, D))) / tol)))
        if size <= max(1e-5 * reach, 1e-3 if reach > 3 else 0): return k + 1, 'ok'
        if k >= 12 and size > .5 * sizes[k - 6]: return k + 1, 'stalled'
        q = As @ z; h = []
        for _ in range(2):
            c = [float(np.dot(p.astype(float), q)) for p in Q]
            for a, p in zip(c, Q): q = q - T(a) * p
            h = c if not h else [a + b for a, b in zip(h, c)]
        l = float(np.linalg.norm(q.astype(float))); q = (q / l).astype(T)
        a = float(np.dot(q.astype(float), r)); r = r - T(a) * q
        D.append(z); Q.append(q); R.append(h + [l]); al.append(a)
    return 100, 'spent'

def run(name, pads, L, inner, own, keep):
    out = []
    for h in (1e-12, 1e-11, 1e-10):
        for off in (1., 2.):
            rng = np.random.default_rng(7)
            n, g, gh, gown, c = block(rng, pads, inner)
            w, wh = 1 / h, off / h
            K = g + w * c; H = (gown if own else gh) + wh * c + 1e-12 * sp.eye(n)
            x = rng.random(n) * .8; big = rng.normal(size=n) * 1e-2; rhs = K @ big
            tol = RELTOL * np.abs(x) + VNTOL
            if pads:
                p = np.arange(N, N + pads)
                B = sp.csc_matrix((np.ones(pads), (p, np.arange(pads))), shape=(n, pads))
                z, zh = w * L, wh * L
                di = rng.normal(size=pads) * 1e-4
                if keep:      # the row stays: held matrix has it too, at the held weight
                    A = sp.bmat([[K, B], [B.T, -z * sp.eye(pads)]]).tocsc()
                    M = sp.bmat([[H, B], [B.T, -zh * sp.eye(pads)]]).tocsc()
                    rhs = A @ np.concatenate([big, di])
                    tol = np.concatenate([tol, RELTOL * keep + np.full(pads, ABSTOL)])
                else:         # taken out exactly: a branch of 1/z in both
                    A = (K + B @ B.T / z).tocsc(); M = (H + B @ B.T / zh).tocsc()
                    rhs = A @ big
            else: A, M = K.tocsc(), H.tocsc()
            lu = sl.splu(M)
            k, how = gcr(A, lu.solve, rhs, tol, np.float32)
            out.append(f"{k}{'' if how == 'ok' else how[0]}")
    print(f"{name:52s}" + ' '.join(f"{o:>5s}" for o in out), flush=True)

print(f"{'directions, f32; step 1 ps, 10 ps, 100 ps, each held at':52s}" + ' '.join(f"{o:>5s}" for o in ['x1', 'x2'] * 3))
run('ideal supply', 0, 0, False, False, 0)
for pads in (1, 10, 100):
    for L in (1e-9, 1e-10):
        run(f'{pads} coil(s) of {L:g} H, taken out', pads, L, False, False, 0)
        run(f'{pads} coil(s) of {L:g} H, row kept, 1 mA', pads, L, False, False, 1e-3)
        run(f'{pads} coil(s) of {L:g} H, row kept, at 0 A', pads, L, False, False, 1e-15)
run('internal nodes, series conductance the mean', 0, 0, True, False, 0)
run('internal nodes, series conductance its own', 0, 0, True, True, 0)
