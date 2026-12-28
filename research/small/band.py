"""How few factors a band of `.ac` needs: a rational Krylov space grown where the residual of the full system is largest, on six kinds of circuit of about 1,000 to 5,000 unknowns, each value drawn within a tenth or more.

    python3 -B band.py [points] [decades] [kind]...     (numpy, scipy; MOST factors, a third of 100 points, ends a kind)

For every kind: the unknowns, the factored frequencies, the solves, the space's dimension, the worst residual over the band against the right side, and the worst error of any unknown against the direct
solve over the largest answer at that frequency, and what residual the direct solve itself leaves. `every` factor carries `MOMENTS` solves. The reduced system is Galerkin's; the residual is taken through the images G V and C V, so it costs no factor.
"""
import sys
import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as sla

MOMENTS, ASKED, MOST = 4, 1e-9, 34
rng = np.random.default_rng(3)
near = lambda v, by=0.1: v * (1 + by * rng.uniform(-1, 1))


class Net:
    def __init__(self, n):
        self.n, self.g, self.c = n, [], []

    def two(self, a, b, g=0.0, c=0.0):
        for into, v in ((self.g, g), (self.c, c)):
            if v:
                for i, j, s in ((a, a, 1), (b, b, 1), (a, b, -1), (b, a, -1)):
                    if i >= 0 and j >= 0:
                        into.append((i, j, s * v))

    def gm(self, out, by, v):
        self.g.append((out, by, v))

    def coil(self, a, b, i, henries, ohms=0.0):
        self.g += [(a, i, 1.0), (i, a, 1.0), (i, i, -ohms)] + ([(b, i, -1.0), (i, b, -1.0)] if b >= 0 else [])
        self.c.append((i, i, -henries))

    def matrices(self):
        make = lambda e: sp.csc_matrix((np.array([v for *_, v in e]), (np.array([i for i, *_ in e]), np.array([j for _, j, _ in e]))), shape=(self.n, self.n)) if e else sp.csc_matrix((self.n, self.n))
        return make(self.g), make(self.c)


def mesh(k=45):  # a supply grid
    net = Net(k * k)
    for y in range(k):
        for x in range(k):
            a = y * k + x
            net.two(a, -1, 1e-9, near(1e-12, 0.5))
            if x + 1 < k: net.two(a, a + 1, near(10))
            if y + 1 < k: net.two(a, a + k, near(10))
    net.two(0, -1, 100)
    return net, 0, "grid of wires"


def amplifiers(stages=700):  # the suite's stages side by side, with an input and an output tree of ten
    net = Net(2 + 3 * stages + 2 * (stages // 10)); tree = 2 + 3 * stages
    net.two(0, -1, 1e3); net.two(1, -1, 1e-6, 1e-14)
    for s in range(stages):
        g, d = 2 + 3 * s, 3 + 3 * s
        i, o = tree + 2 * (s // 10), tree + 2 * (s // 10) + 1
        if s % 10 == 0:
            net.two(0, i, 1e-2); net.two(o, 1, 1e-3)
        net.two(i, g, near(1e-3)); net.two(g, -1, 0, near(3e-15, 0.5)); net.two(g, d, 0, near(1e-15, 0.5)); net.gm(d, g, near(1e-3, 0.5)); net.two(d, -1, near(2.5e-4, 0.5), near(6e-15, 0.5)); net.two(d, o, near(2e-4))
        net.two(4 + 3 * s, d, near(1e-4), near(1e-15))
    return net, 0, "amplifiers side by side"


def filters(bank=300):  # biquads whose corners lie all over the band
    net = Net(1 + 5 * bank); net.two(0, -1, 1e3)
    for f in range(bank):
        a, b, m, p, q = (1 + 5 * f + k for k in range(5))
        corner = 2 * np.pi * 10 ** rng.uniform(2, 9); r = 1e4
        c = 1 / (corner * r)
        net.two(0, a, 1 / r); net.two(a, b, 1 / r); net.two(b, -1, 0, c); net.two(a, m, 0, near(10 * c)); net.two(m, -1, 1.0); net.gm(m, b, -near(1.5))
        net.two(m, p, 1 / r); net.two(p, q, 1 / r, 0); net.two(q, -1, 1 / r, near(c, 0.5)); net.two(p, -1, 0, c)
    return net, 0, "bank of filters, corners apart"


def line(sections=800):  # a wire with inductance, open at its end
    net = Net(2 * sections + 1); net.two(0, -1, 1 / 50.0)
    for k in range(sections):
        net.coil(k, k + 1, sections + 1 + k, near(2.5e-10), 1e-3); net.two(k + 1, -1, 1e-9, near(1e-13))
    return net, 0, "wire with resonances"


def crystals(count=150):  # resonators of a quality of 10,000 beside plain nodes
    net = Net(1 + 4 * count); net.two(0, -1, 1e-3)
    for k in range(count):
        a, b, i, x = (1 + 4 * k + j for j in range(4))
        f = 10 ** rng.uniform(5, 8); henries = 1e-2; c = 1 / (4 * np.pi ** 2 * f * f * henries)
        net.coil(0 if k == 0 else x - 4, a, i, henries, 2 * np.pi * f * henries / 1e4); net.two(a, b, 0, c); net.two(b, -1, 1e-3, 1e-12); net.two(b, x, 1e-4); net.two(x, -1, 1e-5, 1e-12)
    return net, 0, "chain of crystals"


def logic(stages=1500):  # inverters at their bias, each driving the next through a wire
    net = Net(2 * stages); net.two(0, -1, 1e3)
    for s in range(stages - 1):
        a, d = 2 * s, 2 * s + 1
        net.two(a, -1, 1e-12, near(1e-15, 0.5)); net.two(a, d, 0, near(3e-16, 0.5)); net.gm(d, a, near(2e-5, 0.9)); net.two(d, -1, near(1e-4, 0.5), near(1e-15, 0.5)); net.two(d, 2 * s + 2, near(1e-2))
    net.two(2 * stages - 1, -1, 1e-3); net.two(2 * stages - 2, -1, 1e-6)
    return net, 0, "inverters in a chain"


def band(net, source, omegas):
    G, C = net.matrices(); n = net.n
    b = np.zeros(n); b[source] = 1.0
    V = np.zeros((n, 0)); GV, CV = V, V
    factors = solves = 0; taken = set(); worst = [np.inf]
    residual = np.full(len(omegas), np.inf); X = None
    while factors < MOST:
        k = len(omegas) // 2 if factors == 0 else int(np.argmax(residual))
        if k in taken: break
        taken.add(k); s = 1j * omegas[k]
        lu = sla.splu((G + s * C).tocsc().astype(complex)); factors += 1
        x = lu.solve(b.astype(complex)); solves += 1; new = [x]
        for _ in range(MOMENTS - 1):
            x = lu.solve(C @ x); solves += 1; new.append(x / np.linalg.norm(x))
        fresh = np.column_stack([part for v in new for part in (v.real, v.imag)])
        for _ in range(2): fresh = fresh - V @ (V.T @ fresh)
        q, r, p = __import__("scipy.linalg").linalg.qr(fresh / np.maximum(np.linalg.norm(fresh, axis=0), 1e-300), mode="economic", pivoting=True)
        q = q[:, np.abs(np.diag(r)) > 1e-10]
        for _ in range(2): q = np.linalg.qr(q - V @ (V.T @ q))[0]
        V = np.column_stack([V, q]); GV, CV = np.column_stack([GV, G @ q]), np.column_stack([CV, C @ q])
        gr, cr, br = V.T @ GV, V.T @ CV, V.T @ b
        ys = [np.linalg.solve(gr + 1j * w * cr, br) for w in omegas]
        residual = np.array([np.linalg.norm(GV @ y + 1j * w * (CV @ y) - b) for w, y in zip(omegas, ys)])
        worst.append(residual.max())
        if residual.max() <= ASKED: break
        if V.shape[1] > n // 2: break
    errors, floor = [], 0.0
    for w, y in list(zip(omegas, ys))[:: max(1, len(omegas) // 25)]:
        exact = sla.splu((G + 1j * w * C).tocsc().astype(complex)).solve(b.astype(complex))
        floor = max(floor, np.linalg.norm(G @ exact + 1j * w * (C @ exact) - b))
        errors.append(np.abs(V @ y - exact).max() / np.abs(exact).max())
    return n, factors, solves, V.shape[1], residual.max(), max(errors), floor


points, decades = int(sys.argv[1]) if len(sys.argv) > 1 else 100, float(sys.argv[2]) if len(sys.argv) > 2 else 9
omegas = 2 * np.pi * np.logspace(1, 1 + decades, points)
for make in (mesh, amplifiers, filters, line, crystals, logic):
    if sys.argv[3:] and make.__name__ not in sys.argv[3:]: continue
    net, source, name = make()
    n, factors, solves, m, residual, error, floor = band(net, source, omegas)
    print(f"{name:32s} unknowns {n:5d} factors {factors:3d} of {points} solves {solves:3d} dimension {m:3d} residual {residual:.1e} error {error:.1e}; the direct solve leaves {floor:.1e}", flush=True)
