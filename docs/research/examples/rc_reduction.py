#!/usr/bin/env python3
"""Time-constant RC reduction (the TICER idea): before the simulation, eliminate the wire-interior nodes whose time
constant is far below the shortest step, keeping conductance exactly and capacitance to first order.
Topic: ../07-large-and-post-layout.md
Source: ../sources/lead/circuit-core-build-prompt.md (2.2: ESpice 1,004 rows to 128 on a ladder, a mesh reduces little)
Run:   python3 rc_reduction.py          (numpy only)
Checks: port admittance exact at DC and within 2% at 0.1/step; passivity; a ladder shrinks, a tapped mesh keeps its fill.
"""
import numpy as np

def network(n, edges, ground):
    G, C = np.zeros((n, n)), np.zeros((n, n))
    for i, j, g in edges: G[i, i] += g; G[j, j] += g; G[i, j] -= g; G[j, i] -= g
    C[np.diag_indices(n)] += ground
    return G, C

def reduce(G, C, ports, slowest, most_neighbours=4):
    """Eliminate node by node while its time constant C/G is under `slowest`. The congruence x_N = -G_NN^-1 G_NK x_K
    keeps both matrices symmetric and positive semidefinite, so the reduced network stays passive."""
    G, C, keep = G.copy(), C.copy(), list(range(len(G)))
    while True:
        busy = [(np.count_nonzero(G[i, keep]) - 1, i) for i in keep if i not in ports and C[i, i] < slowest * G[i, i]]
        busy = [b for b in busy if b[0] <= most_neighbours]              # more neighbours: fill outweighs the row saved
        if not busy: break
        _, k = min(busy); keep.remove(k); rest = np.array(keep)
        ratio = -G[rest, k] / G[k, k]                                    # each neighbour's share of the node
        C[np.ix_(rest, rest)] += np.outer(ratio, C[k, rest]) + np.outer(C[rest, k], ratio) + C[k, k] * np.outer(ratio, ratio)
        G[np.ix_(rest, rest)] -= np.outer(G[rest, k], G[k, rest]) / G[k, k]
        G[np.abs(G) < 1e-15] = 0
    keep = np.array(keep); return G[np.ix_(keep, keep)], C[np.ix_(keep, keep)], keep

def admittance(G, C, ports, omega):
    Y = G + 1j * omega * C; inner = np.setdiff1d(np.arange(len(G)), ports)
    if len(inner) == 0: return Y[np.ix_(ports, ports)]
    return Y[np.ix_(ports, ports)] - Y[np.ix_(ports, inner)] @ np.linalg.solve(Y[np.ix_(inner, inner)], Y[np.ix_(inner, ports)])

step = 1e-12                                                             # the shortest step the transient will take
rng = np.random.default_rng(1)
n = 400; ladder = network(n, [(i, i + 1, 1 / rng.uniform(1, 5)) for i in range(n - 1)], rng.uniform(.5e-15, 1.5e-15, n))
m = 18; links = [(i, i + 1, .5) for i in range(m * m) if (i + 1) % m] + [(i, i + m, .5) for i in range(m * m - m)]
mesh = network(m * m, links, np.full(m * m, 1e-15))
taps = list(range(0, m * m, 5))                                          # a cell at every fifth mesh node: these stay
for name, (G, C), ports in (("ladder", ladder, [0, n // 2, n - 1]), ("mesh", mesh, taps)):
    Gr, Cr, keep = reduce(G, C, ports, slowest=step / 50)
    ports_reduced = [int(np.flatnonzero(keep == p)[0]) for p in ports]
    worst = {}
    for label, omega in (("DC", 0.0), ("0.1/step", 0.1 / step)):
        exact, small = admittance(G, C, ports, omega), admittance(Gr, Cr, ports_reduced, omega)
        worst[label] = np.abs(exact - small).max() / np.abs(exact).max()
    entries = np.count_nonzero(Gr) / np.count_nonzero(G)
    print(f"{name:6s}: {len(G)} nodes to {len(Gr)}, {entries:.2f} of the entries, admittance error DC {worst['DC']:.0e}, at 0.1/step {worst['0.1/step']:.0e}")
    assert worst["DC"] < 1e-9 and worst["0.1/step"] < 0.02
    assert np.linalg.eigvalsh(Gr).min() > -1e-9 and np.linalg.eigvalsh(Cr).min() > -1e-27
    if name == "ladder": assert len(Gr) < len(G) / 5
