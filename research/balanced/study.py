"""Is an operating point one that time would hold? Tests of it on the matrices `point-matrices` wrote.
Usage: PYTHONPATH=<numpy and scipy> python3 study.py <file>...   |   python3 study.py self
For each file:
  roots   the oracle: eigenvalues s of (G + s C) v = 0 with Re s > 0, by scipy's Arnoldi at real shifts from 1e5 to 1e14 a second,
          real ones (one-sided growth: a latch between its states) apart from pairs (swinging: an oscillator)
  push    a random push in every unknown, then `STEPS` linear backward Euler steps at each length of a ladder: a root s > 0 multiplies its
          own nodes by 1 / (1 - h s) a step, over 1.33 for h s from 0.25 to 1.75, and every stable root shrinks. Told: the nodes that grew so in each of the last two steps
  cells   fails where a series resistance hides a loop (`mem_plus`): the matrix at a slow shift cut into strongly coupled cells: every row matched to a column (largest product), an entry kept where it is over
          EPS of its row's matched one, the strongly connected parts; the cells whose determinant has the other sign at a femtosecond
  flips   a first cheap test, which fails: pivots turn in pairs on good points. G + 1e3 C factored with pivoting, G + 1e15 C in the same order; the rows whose pivot has the other sign"""
import sys, time
import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as sla
from scipy.sparse import csgraph

SIGMA = 1e15  # a femtosecond: above every root
SLOW = 1e7  # 100 ns, in place of zero: a slower growth is no latch, and a node without a DC path has a root at zero up to rounding (C13)


def read(path):
    data = open(path, "rb").read()
    head, names, body = data.split(b"\n", 2)
    w = head.split()
    n, nodes, g, c = int(w[1]), int(w[3]), int(w[5]), int(w[7])
    at, parts = 0, []
    for kind, count in (("<u4", n + 1), ("<u4", g), ("<u4", n + 1), ("<u4", c), ("<f8", g), ("<f8", c), ("<f8", n)):
        a = np.frombuffer(body, kind, count, at); at += a.nbytes; parts.append(a)
    gs, gr, cs, cr, gv, cv, x = parts
    return sp.csc_matrix((gv, gr, gs), (n, n)), sp.csc_matrix((cv, cr, cs), (n, n)), x, names.decode().split()


def scaled(G, C):
    """Every row by the largest of what it holds of G and of C at a picosecond: node equations and branches alike."""
    size = np.maximum(abs(G).max(axis=1).toarray().ravel(), 1e12 * abs(C).max(axis=1).toarray().ravel())
    D = sp.diags(1 / np.where(size > 0, size, 1))
    return (D @ G).tocsc(), (D @ C).tocsc()


def roots(G, C):
    found = []
    for shift in 10.0 ** np.arange(5, 14.5, 0.5):
        try:
            lu = sla.splu((G + shift * C).tocsc())
        except RuntimeError:
            continue
        op = sla.LinearOperator(G.shape, matvec=lambda v: lu.solve(C @ v), dtype=float)
        try:
            values = sla.eigs(op, k=min(12, G.shape[0] - 2), which="LM", return_eigenvectors=False, tol=1e-6, maxiter=20)
        except sla.ArpackNoConvergence as e:
            values = e.eigenvalues
        except Exception:
            continue
        for v in values:
            if abs(v) == 0:
                continue
            s = shift - 1 / v
            if s.real > 1e3 and abs(s - shift) < 3 * shift and not any(abs(s - f) < 1e-4 * abs(f) for f in found):
                found.append(s)
    real = sorted(s.real for s in found if abs(s.imag) < 1e-6 * abs(s.real))
    return real, [s for s in found if s.imag > 1e-6 * abs(s.real)]


def flips(G, C, sigma=SIGMA, slow=SLOW):
    began = time.perf_counter()
    lu = sla.splu((G + slow * C).tocsc(), permc_spec="COLAMD", diag_pivot_thresh=0.1)
    first = time.perf_counter() - began
    order_r = np.argsort(lu.perm_r); order_c = np.argsort(lu.perm_c)  # row and column of each step
    A = (G + sigma * C).tocsc()[order_r][:, order_c].tocsc()
    began = time.perf_counter()
    other = sla.splu(A, permc_spec="NATURAL", diag_pivot_thresh=0.0, options=dict(Equil=False, SymmetricMode=False))
    second = time.perf_counter() - began
    kept = np.array_equal(other.perm_r, np.arange(len(other.perm_r))) and np.array_equal(other.perm_c, np.arange(len(other.perm_c)))
    a, b = lu.U.diagonal(), other.U.diagonal()
    turned = np.nonzero(np.sign(a) != np.sign(b))[0]
    return order_c[turned], kept, first, second, np.abs(b).min() / np.abs(b).max()


def cells(G, C, eps, sigma=SIGMA, slow=SLOW):
    low, high = (G + slow * C).tocsr(), (G + sigma * C).tocsr()
    n = G.shape[0]
    low.eliminate_zeros()
    size = abs(low); top = size.max(axis=1).toarray().ravel()
    cost = size.copy(); cost.data = 1 + np.log(np.repeat(top, np.diff(size.indptr)) / size.data)
    rows, columns = csgraph.min_weight_full_bipartite_matching(cost)
    column_of = np.empty(n, int); column_of[rows] = columns
    L, H = low[:, column_of].tocsr(), high[:, column_of].tocsr()  # row i is matched to column i now
    diagonal = abs(L.diagonal())
    strong = abs(L).tocsr(); strong.data = (strong.data > eps * np.repeat(diagonal, np.diff(strong.indptr))).astype(float); strong.eliminate_zeros()
    count, label = csgraph.connected_components(strong, directed=True, connection="strong")
    order = np.argsort(label, kind="stable"); starts = np.searchsorted(label[order], np.arange(count + 1))
    turned, largest = [], 0
    for k in np.nonzero(np.diff(starts) > 1)[0]:
        at = order[starts[k]:starts[k + 1]]; largest = max(largest, len(at))
        signs = []
        for M in (L, H):
            B = M[at][:, at]
            if len(at) <= 200:
                signs.append(np.linalg.slogdet(B.toarray())[0])
            else:
                lu = sla.splu(B.tocsc()); parity = lambda q: (-1) ** (len(q) - csgraph.connected_components(sp.csr_matrix((np.ones(len(q)), (np.arange(len(q)), q))), directed=False)[0])
                signs.append(np.prod(np.sign(lu.U.diagonal())) * parity(lu.perm_r) * parity(lu.perm_c))
        if signs[0] * signs[1] < 0:
            turned.append(column_of[at])
    return turned, int((np.diff(starts) > 1).sum()), largest


def cells_cheap(G, nodes, eps, gmin=1e-12, big=1e6):
    """`cells` on what an operating point has already: no C, a large conductance from every node to ground in its place (the parity of the
    real growing roots does not ask which positive capacitances stand there), and the pivots of G's own factor as the matching. Unscaled G."""
    n = G.shape[0]; on = sp.diags((np.arange(n) < nodes).astype(float)).tocsc()
    low, high = (G + gmin * on).tocsc(), (G + big * on).tocsr()
    lu = sla.splu(low, permc_spec="COLAMD", diag_pivot_thresh=0.001)
    column_of = np.empty(n, int); column_of[np.argsort(lu.perm_r)] = np.argsort(lu.perm_c)
    L, H = low.tocsr()[:, column_of].tocsr(), high[:, column_of].tocsr()
    diagonal = abs(L.diagonal()); strong = abs(L).tocsr()
    strong.data = (strong.data > eps * np.repeat(diagonal, np.diff(strong.indptr))).astype(float); strong.eliminate_zeros()
    count, label = csgraph.connected_components(strong, directed=True, connection="strong")
    order = np.argsort(label, kind="stable"); starts = np.searchsorted(label[order], np.arange(count + 1)); turned, largest = [], 0
    for k in np.nonzero(np.diff(starts) > 1)[0]:
        at = order[starts[k]:starts[k + 1]]; largest = max(largest, len(at))
        if len(at) > 1500:
            continue
        a, b = (np.linalg.slogdet(M[at][:, at].toarray())[0] for M in (L, H))
        if a * b < 0:
            turned.append(column_of[at])
    return turned, int((np.diff(starts) > 1).sum()), largest


def structural_match(G):
    """The core's `transversal.match`: every structural diagonal, then shortest augmenting paths. The column of each row."""
    n, starts, rows = G.shape[0], G.indptr, G.indices
    row_of, column_of = np.full(n, -1), np.full(n, -1)
    for c in range(n):
        if (rows[starts[c]:starts[c + 1]] == c).any():
            row_of[c] = column_of[c] = c
    for start in np.nonzero(row_of < 0)[0]:
        back, queue, last = {}, [start], None
        for c in queue:
            for r in rows[starts[c]:starts[c + 1]]:
                if r in back:
                    continue
                back[r] = c
                if column_of[r] < 0:
                    last = r; break
                queue.append(column_of[r])
            if last is not None:
                break
        if last is None:
            return None
        while True:
            c = back[last]; given = row_of[c]; row_of[c] = last; column_of[last] = c
            if c == start:
                break
            last = given
    return column_of


def cells_core(G, nodes, eps, against="matched", gmin=1e-12, big=1e6, dense_max=400):
    """`cells_cheap` with what the core has: its structural matching, whatever solver the point was found with."""
    n = G.shape[0]; G = G.tocsc(); G.sort_indices(); column_of = structural_match(G)
    on = sp.diags((np.arange(n) < nodes).astype(float)).tocsc()
    L, H = ((G + v * on).tocsr()[:, column_of].tocsr() for v in (gmin, big))
    strong = abs(L).tocsr(); size = abs(L.diagonal()) if against == "matched" else abs(L).max(axis=1).toarray().ravel()
    strong.data = (strong.data > eps * np.repeat(size, np.diff(strong.indptr))).astype(float); strong.eliminate_zeros()
    count, label = csgraph.connected_components(strong, directed=True, connection="strong")
    order = np.argsort(label, kind="stable"); starts = np.searchsorted(label[order], np.arange(count + 1)); turned, largest, over = [], 0, 0
    for k in np.nonzero(np.diff(starts) > 1)[0]:
        at = order[starts[k]:starts[k + 1]]; largest = max(largest, len(at))
        if len(at) > dense_max:
            over += 1; continue
        a, b = (np.linalg.slogdet(M[at][:, at].toarray())[0] for M in (L, H))
        if a * b < 0:
            turned.append(column_of[at])
    return turned, over, largest


def cells_recut(G, nodes, cuts=(1e-3, 1e-2, 1e-1), dense_max=64, gmin=1e-12, big=1e6):
    """What the core does: `cells_core` against the row's largest entry, a cell of over `dense_max` cut again at the next of `cuts`.
    The cells turned, those still too large at the last cut with their unknowns, the cells judged."""
    n = G.shape[0]; G = G.tocsc(); G.sort_indices(); column_of = structural_match(G)
    on = sp.diags((np.arange(n) < nodes).astype(float)).tocsc()
    L, H = ((G + v * on).tocsr()[:, column_of].tocsr() for v in (gmin, big))
    A = abs(L).tocoo(); size = abs(L).max(axis=1).toarray().ravel(); share = A.data / size[A.row]
    open_, turned, judged, left = np.ones(n, bool), [], 0, []
    for cut in cuts:
        keep = (share > cut) & open_[A.row] & open_[A.col]
        count, label = csgraph.connected_components(sp.csr_matrix((np.ones(keep.sum()), (A.row[keep], A.col[keep])), (n, n)), directed=True, connection="strong")
        order = np.argsort(label, kind="stable"); starts = np.searchsorted(label[order], np.arange(count + 1)); was, open_, left = open_, np.zeros(n, bool), []
        for k in np.nonzero(np.diff(starts) > 1)[0]:
            at = order[starts[k]:starts[k + 1]]
            if not was[at[0]]:
                continue
            if len(at) > dense_max:
                open_[at] = True; left.append(len(at)); continue
            judged += 1
            a, b = (np.linalg.slogdet(M[at][:, at].toarray())[0] for M in (L, H))
            if a * b < 0:
                turned.append(column_of[at])
        if not left:
            break
    return turned, left, judged


LADDER = [1e-11 * 7 ** k for k in range(5)]  # h s in 0.25 to 1.75 for s from 1e7 to 1.75e11
STEPS = 4


def push(G, C, nodes, seed=1, ladder=LADDER, steps=STEPS):
    """Per length: the nodes whose push grew by over 1.3 in each of the last two steps, and by how much at most. Unscaled matrices."""
    start = np.random.default_rng(seed).uniform(-1, 1, G.shape[0]); start[nodes:] = 0
    told, spent = [], 0.0
    for h in ladder:
        began = time.perf_counter()
        A = C / h; lu = sla.splu((G + A).tocsc()); d = [start]
        for _ in range(steps):
            d.append(lu.solve(A @ d[-1]))
        spent += time.perf_counter() - began
        a, b, c = (v[:nodes] for v in d[-3:])
        floor = 1e-6 * abs(start).max()
        with np.errstate(all="ignore"):
            grew = (abs(b) > 1.3 * abs(a)) & (abs(c) > 1.3 * abs(b)) & (abs(c) > floor) & ((c / b) * (b / a) > 0)
            told.append((h, np.nonzero(grew)[0], float((abs(c[grew]) / abs(b[grew])).max()) if grew.any() else 0.0))
    return told, spent


def cell(k, unlike=0.0):
    """A cross-coupled pair with gain k, its loads 1 S and 1 F: roots k - 1 and -k - 1."""
    return np.array([[1.0, k], [k * (1 + unlike), 1.0]]), np.eye(2)


def self_test():
    # Oracle: by hand. A pair grows one-sided where k > 1; a ring of three with gain k swings and grows where k > 2.
    def tell(blocks, couple=0.0):
        G = sp.block_diag([b[0] for b in blocks]).tolil(); C = sp.block_diag([b[1] for b in blocks])
        n = G.shape[0]
        for i in range(0, n - 2, 2):
            G[i, i + 2] += couple; G[i + 2, i] += couple
        return len(flips(sp.csc_matrix(G), sp.csc_matrix(C), 1e6, 0)[0])
    ring = lambda k: (np.array([[1.0, 0, k], [k, 1.0, 0], [0, k, 1.0]]), np.eye(3))
    assert tell([cell(3)]) % 2 == 1 and tell([cell(0.5)]) == 0
    assert tell([cell(3)] * 8, 1e-3) >= 8 and tell([cell(0.5)] * 8, 1e-3) == 0
    assert tell([ring(4)]) % 2 == 0, tell([ring(4)])
    # The pair with k = 3 has a root at 2: at h = 0.25 it doubles a step; the ring with k = 4 has 1 + 3.46i, which turns.
    P = lambda blocks, h: len(push(*[sp.csc_matrix(sp.block_diag([b[j] for b in blocks])) for j in (0, 1)], sum(len(b[0]) for b in blocks), ladder=[h], steps=12)[0][0][1])
    assert P([cell(3)] * 8 + [cell(0.5)] * 3, 0.25) == 16 and P([cell(0.5)] * 3, 0.25) == 0
    M = lambda blocks: [sp.csc_matrix(sp.block_diag([b[j] for b in blocks])) for j in (0, 1)]
    assert len(cells(*M([cell(3)] * 8 + [cell(0.5)] * 3 + [ring(4)]), 1e-2, 1e6, 1e-3)[0]) == 8
    print("self test passed: pairs, eight pairs alike, a ring:", tell([cell(3)]), tell([cell(3)] * 8, 1e-3), tell([ring(4)]))


if __name__ == "__main__":
    if sys.argv[1:] == ["self"]:
        sys.exit(self_test())
    for path in sys.argv[1:]:
        G, C, x, names = read(path)
        G, C = scaled(G, C)
        real, pairs = roots(G, C)
        real, pairs = [s for s in real if s > SLOW], [s for s in pairs if s.real > SLOW]
        latches = [(eps, *cells(G, C, eps)) for eps in (0.3, 0.1, 0.03, 0.01, 0.001)]
        turned, kept, first, second, spread = flips(G, C)
        name = lambda u: names[u] if u < len(names) else f"#{u}"
        print(f"{path.split('/')[-1]}: n {G.shape[0]}; growing roots real {len(real)} {[f'{s:.2g}' for s in real[-3:]]}, pairs {len(pairs)} {[f'{s.real:.2g}+{s.imag:.2g}i' for s in pairs[:2]]}; "
              + "; ".join(f"eps {eps:g}: {len(t)} cells turned of {many}, largest {big}" for eps, t, many, big in latches) + f"; nodes {[name(u) for t in latches[2][1][:2] for u in t[:5]]}; "
              f"pivots turned {len(turned)} {[name(u) for u in turned[:4]]}; order kept {kept}, spread {spread:.1g}, factors {1e3*first:.1f} and {1e3*second:.1f} ms", flush=True)
