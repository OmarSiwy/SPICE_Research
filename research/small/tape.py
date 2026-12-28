"""Writes one circuit's iteration as flat lists for tape.zig: the coverage table's dump in; every list, the values and the dense answer out.

    python3 -B tape.py <dump.txt> <out.bin>

The circuit's own nodes, sources, coils and linear elements stand as they are. A device is its structure alone: its inner nodes behind its series resistances, a full block of
conductances and of charges between the inner ones, a current and a charge a node; the numbers in it are made up (a leaky network with a transconductance), for what is timed is
the arithmetic around the models. So the unknowns are the core's own count, asserted against it by the caller. Grounded ideal sources leave the factor, as in the core; their
currents are taken back from their rows. Pivots by Markowitz's count among entries within a thousandth of the column's largest.
"""
import random, struct, sys


def structure(model, parameters, nodes, fresh):
    """(series resistances [(a, b)], blocks [[node...]]) of one device: `fresh()` makes an inner node."""
    given = lambda *names: any(parameters.get(n, 0.0) != 0 for n in names)
    if model == "diode":
        a, c = nodes[:2]
        if given("rs"):
            inner = fresh(); return [(a, inner)], [[inner, c]]
        return [], [[a, c]]
    if model in ("gummel_poon",):
        c, b, e = nodes[:3]; series, inner = [], []
        for node, name in ((c, "rc"), (b, "rb"), (e, "re")):
            if given(name):
                x = fresh(); series.append((node, x)); inner.append(x)
            else:
                inner.append(node)
        return series, [inner, [b, inner[1]]]  # the base's resistance follows the current: a block of its own
    if model == "jfet":
        d, g, s = nodes[:3]; dx, sx = fresh(), fresh()
        return [(d, dx), (s, sx)], [[dx, g, sx]]
    if model == "vdmos":
        d, g, s = nodes[:3]; dx, gx, sx, body = fresh(), fresh(), fresh(), fresh()
        return [(d, dx), (g, gx), (s, sx), (body, d)], [[dx, gx, sx], [s, body]]
    if model == "mos2":
        d, g, s, b = nodes[:4]; dx, sx = fresh(), fresh()
        return [(d, dx), (s, sx)], [[dx, g, sx, b]]
    if model == "bsim4va":
        return [], [list(nodes[:4])]
    sys.exit("no structure for " + model)


def read(path):
    random.seed(1)
    names, cards = {"0": -1}, {}
    linear, dynamic, blocks, fixed, coils, controlled, waves = [], [], [], [], [], [], 0
    lines = [l.split() for l in open(path) if l.strip()]
    for w in lines:
        if w[0] == "node":
            names[w[1]] = len(names) - 1
    count = len(names) - 1
    def fresh():
        nonlocal count
        count += 1
        return count - 1
    late = []
    for w in lines:
        kind = w[0]
        if kind == "card":
            cards[w[1]] = (w[2], {k: float(v) for k, v in (p.split("=") for p in w[w.index("parameters") + 1:])})
        elif kind == "r":
            linear.append((names[w[1]], names[w[2]], 1 / float(w[3])))
        elif kind == "c":
            dynamic.append((names[w[1]], names[w[2]], float(w[3])))
        elif kind == "l":
            late.append(("l", names[w[1]], names[w[2]], float(w[3])))
        elif kind[0] == "v" and kind not in ("vccs",):
            waves += kind != "vdc"
            if names[w[2]] == -1:
                fixed.append(names[w[1]])
            else:
                late.append(("v", names[w[1]], names[w[2]]))
        elif kind == "x":
            model, parameters = cards[w[1]]; nodes = [names[n] for n in w[3:]]
            if model in ("vccs", "vcvs", "cccs", "ccvs"):
                late.append((model, *nodes, parameters.get("gain", 1.0)))
            else:
                series, own = structure(model, parameters, nodes, fresh)
                linear += [(a, b, 1.0) for a, b in series]; blocks += own
    entries = []  # (row, column, constant, by the step's weight)
    for a, b, g in linear:
        entries += [(a, a, g, 0), (b, b, g, 0), (a, b, -g, 0), (b, a, -g, 0)]
    for a, b, c in dynamic:
        entries += [(a, a, 0, c), (b, b, 0, c), (a, b, 0, -c), (b, a, 0, -c)]
    for e in late:
        if e[0] == "l":
            i = fresh(); _, a, b, henries = e
            entries += [(a, i, 1, 0), (b, i, -1, 0), (i, a, 1, 0), (i, b, -1, 0), (i, i, 0, -henries)]
        elif e[0] == "v":
            i = fresh(); _, a, b = e
            entries += [(a, i, 1, 0), (b, i, -1, 0), (i, a, 1, 0), (i, b, -1, 0)]
        elif e[0] == "vccs":
            _, p, m, cp, cm, gain = e
            entries += [(p, cp, gain, 0), (m, cm, gain, 0), (p, cm, -gain, 0), (m, cp, -gain, 0)]
        elif e[0] == "vcvs":
            _, p, m, cp, cm, gain = e; i = fresh()
            entries += [(p, i, 1, 0), (m, i, -1, 0), (i, p, 1, 0), (i, m, -1, 0), (i, cp, -gain, 0), (i, cm, gain, 0)]
        else:
            _, p, m, cp, cm, gain = e; i = fresh()
            entries += [(cp, i, 1, 0), (cm, i, -1, 0), (i, cp, 1, 0), (i, cm, -1, 0), (p, i, gain, 0), (m, i, -gain, 0)]
    return count, fixed, waves, [e for e in entries if e[0] >= 0 and e[1] >= 0], blocks


def main():
    count, fixed, waves, constant, blocks = read(sys.argv[1])
    unknowns = count + len(fixed)
    free = [n for n in range(count) if n not in fixed]
    place = {n: k for k, n in enumerate(free)}
    n, weight = len(free), 1e9
    cells, currents, gathers = [], [], []  # (row, column, conductance, capacitance); (row, value); node
    for nodes in blocks:
        t = len(nodes)
        size = 10.0 ** random.uniform(-4, -2)
        for r, a in enumerate(nodes):
            gathers.append(a)
            currents.append((a, random.uniform(-1, 1) * size, random.uniform(-1, 1) * 1e-13))
            for c, b in enumerate(nodes):
                g = size * (t if r == c else -random.uniform(0.3, 0.9)); q = 1e-13 * (t if r == c else -random.uniform(0.3, 0.9))
                cells.append((a, b, g, q))
    dense = [[0.0] * n for _ in range(n)]
    where = set()
    for a, b, g, c in constant + cells:
        if a in place and b in place:
            dense[place[a]][place[b]] += g + weight * c; where.add((place[a], place[b]))
    for k in range(n):  # what every node leaks, so that no made-up block leaves one afloat
        if (k, k) in where:
            dense[k][k] += 1e-9
    right = [random.uniform(-1, 1) * 1e-3 for _ in range(n)]
    # The pivots.
    work, rows, columns, order, pattern = [r[:] for r in dense], set(range(n)), set(range(n)), [], set(where)
    for _ in range(n):
        best = None
        for c in columns:
            top = max(abs(work[r][c]) for r in rows)
            for r in rows:
                if (r, c) in pattern and top > 0 and abs(work[r][c]) >= 1e-3 * top:
                    cost = (sum((r, k) in pattern for k in columns) - 1) * (sum((k, c) in pattern for k in rows) - 1)
                    if best is None or (cost, -abs(work[r][c])) < best[0]:
                        best = ((cost, -abs(work[r][c])), r, c)
        _, r, c = best
        order.append((r, c)); rows.remove(r); columns.remove(c)
        for i in rows:
            if (i, c) in pattern:
                f = work[i][c] / work[r][c]
                for j in columns:
                    if (r, j) in pattern:
                        work[i][j] -= f * work[r][j]; pattern.add((i, j))
    step_of_row, step_of_column = {r: k for k, (r, _) in enumerate(order)}, {c: k for k, (_, c) in enumerate(order)}
    at = lambda r, c: (step_of_row[r], step_of_column[c])
    filled = sorted((at(r, c) for r, c in pattern))
    # Slots: the strict lower part by column, the diagonal, the strict upper part by row.
    lower = sorted(((i, j) for i, j in filled if i > j), key=lambda e: (e[1], e[0]))
    upper = [(i, j) for i, j in filled if i < j]
    slot = {e: k for k, e in enumerate(lower)}
    slot |= {(k, k): len(lower) + k for k in range(n)}
    slot |= {e: len(lower) + n + k for k, e in enumerate(upper)}
    # The matrix keeps slots of its own, on its own pattern, and one cell more that holds zero; the factor is made column by column in a working
    # column and only finished values are stored, as the core's rule asks (O-NV, docs/research/14-references-and-patents.md).
    own = {at(r, c): k for k, (r, c) in enumerate(sorted(where, key=lambda e: (at(*e)[1], at(*e)[0])))}
    zero = len(own)
    loads, products, stores, per_pivot = [], [], [], []
    for j in range(n):
        column = [i for i in range(n) if (i, j) in slot]
        loads += [(i, own.get((i, j), zero)) for i in column]
        before = len(products)
        for k in (k for k in column if k < j):
            products += [(i, slot[(i, k)], k) for i in range(k + 1, n) if (i, k) in slot]
        stores += [(slot[(k, j)], k) for k in column if k < j] + [(slot[(i, j)], i) for i in column if i > j]
        per_pivot.append((len(column), len(products) - before, sum(k < j for k in column), sum(i > j for i in column)))
    base = [0.0] * (len(own) + 1)
    for a, b, g, c in constant:
        if a in place and b in place:
            base[own[at(place[a], place[b])]] += g + weight * c
    for k in range(n):
        if (k, k) in where:
            base[own[at(k, k)]] += 1e-9
    terms = [(own[at(place[a], place[b])], k) for k, (a, b, _, _) in enumerate(cells) if a in place and b in place]
    adds = [(step_of_row[place[a]], k) for k, (a, _, _) in enumerate(currents) if a in place]
    # Forward: b[i] -= l b[j]; backward: b[i] -= u b[j], then the division.
    forward = [(i, slot[(i, j)], j) for i, j in lower]
    backward = [(i, slot[(i, j)], j) for i, j in sorted(upper, key=lambda e: (-e[0], e[1]))]
    per_row = [sum(e[0] == i for e in upper) for i in range(n - 1, -1, -1)]
    # A fixed node's current: its row against the step of the free ones.
    recovered = [(fixed.index(a), k, step_of_column[place[b]]) for k, (a, b, _, _) in enumerate(cells) if a in fixed and b in place]
    # The answer by elimination with full column pivoting's poorer cousin: rows by size.
    a = [dense[r][:] + [right[r] + sum(v + weight * q for row, v, q in currents if row == free[r])] for r in range(n)]
    for k in range(n):
        p = max(range(k, n), key=lambda r: abs(a[r][k])); a[k], a[p] = a[p], a[k]
        for r in range(k + 1, n):
            f = a[r][k] / a[k][k]
            if f:
                for c in range(k, n + 1):
                    a[r][c] -= f * a[k][c]
    x = [0.0] * n
    for k in range(n - 1, -1, -1):
        x[k] = (a[k][n] - sum(a[k][c] * x[c] for c in range(k + 1, n))) / a[k][k]
    wanted = [x[order[k][1]] for k in range(n)]
    ordered = [right[order[k][0]] for k in range(n)]
    lists = [terms, adds, loads, products, stores, per_pivot, forward, backward, per_row, recovered, [step_of_column[place[a]] if a in place else n for a in gathers]]
    values = [base, [c[2] for c in cells], [c[3] for c in cells], [c[1] for c in currents], [c[2] for c in currents], ordered, wanted]
    with open(sys.argv[2], "wb") as out:
        out.write(struct.pack("<8I", unknowns, n, len(lower), len(upper), len(cells), len(currents), len(fixed), waves))
        for one in lists:
            flat = [v for e in one for v in (e if isinstance(e, tuple) else (e,))]
            out.write(struct.pack("<I", len(flat)) + struct.pack(f"<{len(flat)}H", *flat))
        for one in values:
            out.write(struct.pack("<I", len(one)) + struct.pack(f"<{len(one)}d", *one))
    print(sys.argv[1].split("/")[-1], "unknowns", unknowns, "in the factor", n, "terms", len(terms) + len(adds), "slots", len(slot), "products", len(products), "divisions", len(lower) + n, "solve", len(forward) + len(backward), "charges", len(currents))


main()
