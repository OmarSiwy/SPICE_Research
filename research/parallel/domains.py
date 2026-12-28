"""Domains of a layout solved apart, with and without overlap and a coarse solve, against the one held inverse of the whole device-free matrix:
how many applications GMRES takes. A count on stand-in transistors: wires and capacitors are the layout's own, a transistor is a conductance, a
transconductance and two capacitances drawn from its on or off state, for the question is what the wires need.

    python3 domains.py DECKS name...

The device-free matrix P = G + 2 C / h, h = 10 ps, sources taken out; the exact one A = P + transistors. Every way is followed by the same
sweep with A's own diagonal, as the core's card path has it, so they differ only in how P is inverted.

**It decided nothing** (28 December 2026): behind the whole inverse these stand-in matrices take 77 to 236 applications, where the core's own of the
same layouts take 7 a round. Give it matrices dumped from a run before anybody believes a ratio.
"""
import pathlib, sys, time
import numpy as np
import scipy.sparse as sp
import scipy.sparse.linalg as sla

H = 10e-12


def matrices(path, seed=1):
    names, held, rows = {}, {"0"}, {"r": [], "c": [], "m": []}
    for line in open(path):
        w = line.split()
        if not w:
            continue
        if w[0] == "node":
            names[w[1]] = len(names)
        elif w[0] in ("vdc", "vpulse"):
            held.add(w[1])
        elif w[0] in ("r", "c"):
            rows[w[0]].append((w[1], w[2], float(w[3])))
        elif w[0] == "m":
            rows["m"].append((w[2], w[3], w[4]))
    free = {n: i for i, n in enumerate(k for k in names if k not in held)}
    at = lambda n: free.get(n, -1)
    i, j, v = [], [], []

    def between(a, b, g):
        for x, y, s in ((a, a, g), (b, b, g), (a, b, -g), (b, a, -g)):
            if x >= 0 and y >= 0:
                i.append(x), j.append(y), v.append(s)
    for a, b, ohms in rows["r"]:
        between(at(a), at(b), 1 / max(ohms, 1e-3))
    for a, b, farads in rows["c"]:
        between(at(a), at(b), 2 * farads / H)
    n = len(free)
    # What the core adds to its device-free matrix: a gate's mean charge, so that no row is empty.
    for d, g, s in rows["m"]:
        between(at(g), -1, 2 * 0.5e-15 / H)
        between(at(d), -1, 2 * 0.3e-15 / H)
        between(at(s), -1, 2 * 0.3e-15 / H)
    passive = sp.csr_matrix((v, (i, j)), (n, n)) + 1e-12 * sp.eye(n, format="csr")
    i, j, v = [], [], []
    draw = np.random.default_rng(seed)
    for d, g, s in rows["m"]:
        d, g, s = at(d), at(g), at(s)
        state = draw.uniform()
        between(g, s, 2 * draw.uniform(0, 0.5e-15) / H)
        if state < 0.3:  # on
            between(d, s, 10 ** draw.uniform(-4.5, -3))
        elif state < 0.4:  # switching
            between(d, s, 10 ** draw.uniform(-5.5, -4.5))
            gm = 10 ** draw.uniform(-4, -3)
            for x, sign in ((d, 1), (s, -1)):
                for y, other in ((g, 1), (s, -1)):
                    if x >= 0 and y >= 0:
                        i.append(x), j.append(y), v.append(sign * other * gm)
    return passive.tocsc(), (passive + sp.csr_matrix((v, (i, j)), (n, n))).tocsr()


def cut(matrix, size):
    """Domains of at most `size` rows: halved by breadth-first order from a far row, over couplings that are not tiny."""
    diagonal = np.abs(matrix.diagonal())
    coo = matrix.tocoo()
    strong = np.abs(coo.data) > 1e-3 * np.minimum(diagonal[coo.row], diagonal[coo.col])
    graph = sp.csr_matrix((np.ones(strong.sum()), (coo.row[strong], coo.col[strong])), matrix.shape)
    parts, todo = [], [np.arange(matrix.shape[0])]
    while todo:
        part = todo.pop()
        if len(part) <= size:
            parts.append(part)
            continue
        inner = graph[part][:, part]
        _, label = sp.csgraph.connected_components(inner, directed=False)
        order = []
        for c in range(label.max() + 1):
            first = np.flatnonzero(label == c)[0]
            far = sp.csgraph.breadth_first_order(inner, first, directed=False, return_predecessors=False)[-1]
            order.append(sp.csgraph.breadth_first_order(inner, far, directed=False, return_predecessors=False))
        order = np.concatenate(order)
        half = len(part) // 2
        todo += [part[order[:half]], part[order[half:]]]
    # Small ones share a domain: a card wants equal work.
    parts.sort(key=len)
    joined = []
    for part in parts:
        if joined and len(joined[-1]) + len(part) <= size:
            joined[-1] = np.concatenate([joined[-1], part])
        else:
            joined.append(part)
    return joined


def solver(passive, exact, way, size, overlap):
    diagonal = 1 / exact.diagonal()
    if way == "whole":
        factor = sla.splu(passive)
        inverse = factor.solve
    else:
        parts = cut(passive, size)
        pattern = (abs(passive) > 0).astype(np.int8).tocsr()
        blocks = []
        for part in parts:
            wide = part
            for _ in range(overlap):
                wide = np.unique(np.concatenate([wide, pattern[wide].indices]))
            own = np.isin(wide, part)
            blocks.append((wide, part, own, sla.splu(passive[wide][:, wide].tocsc())))
        if way == "coarse":
            onto = sp.csr_matrix((np.ones(passive.shape[0]), (np.concatenate([np.full(len(p), k) for k, p in enumerate(parts)]), np.concatenate(parts))), (len(parts), passive.shape[0]))
            small = sla.splu((onto @ passive @ onto.T).tocsc())

        def inverse(r):
            x = np.zeros_like(r)
            if way == "coarse":
                x = onto.T @ small.solve(onto @ r)
                r = r - passive @ x
            for wide, part, own, factor in blocks:
                x[wide[own]] += factor.solve(r[wide])[own]
            return x

    def apply(r):
        x = inverse(r)
        return x + diagonal * (r - exact @ x)
    return sla.LinearOperator(exact.shape, apply)


def applications(exact, before, right):
    count = 0

    def one(_):
        nonlocal count
        count += 1
    # Rows by their own diagonal, as the card's kernels have them: a wire of a milliohm else hides every small node.
    scale = 1 / exact.diagonal()
    scaled = sp.diags(scale) @ exact
    behind = sla.LinearOperator(exact.shape, lambda y: scaled @ before.matvec(y / scale))
    _, info = sla.gmres(behind, scale * right, rtol=1e-3, atol=0, restart=200, maxiter=2, callback=one, callback_type="pr_norm")
    return count if info == 0 else 9999


if __name__ == "__main__":
    for name in sys.argv[2:]:
        passive, exact = matrices(pathlib.Path(sys.argv[1]) / f"{name}.txt")
        draw = np.random.default_rng(2)
        # A right side as a step has it: some devices' currents.
        rights = [exact @ (draw.standard_normal(exact.shape[0]) * (draw.uniform(size=exact.shape[0]) < 0.05)) for _ in range(3)]
        print(f"{name}: {exact.shape[0]} rows", flush=True)
        whole = None
        for way, size, overlap in (("whole", 0, 0), ("apart", 256, 0), ("apart", 1024, 0), ("apart", 256, 2), ("apart", 1024, 2), ("coarse", 256, 0), ("coarse", 256, 2), ("coarse", 1024, 2)):
            began = time.time()
            before = solver(passive, exact, way, size, overlap)
            each = [applications(exact, before, r) for r in rights]
            whole = whole or np.mean(each)
            print(f"  {way:6s} size {size:5d} overlap {overlap}: applications {each}, {np.mean(each) / whole:.2f} of the whole's, {time.time() - began:.0f} s", flush=True)
