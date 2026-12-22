"""Shows: root staging and source elimination. A MOS model has 18 unknowns, but a card collapses the
internal ones onto 4 terminals; the kernel then stages terminal rows only, against a reference terminal
whose row and column are minus the sums of the others. Known node voltages leave the matrix, so a
transistor on a rail stamps fewer cells still. The answers equal the full path's.
Topic: ../10-device-evaluation.md and ../11-cpu-architecture.md
Source: r5/small section 4 (S2, S3), r5/evaluation section 3; the numbers printed are counts
Run: python3 root_staging.py
"""
import numpy as np

rng = np.random.default_rng(1)
unknowns, terminals = 18, 4
root = np.array([0, 1, 2, 3] + [int(rng.integers(0, 4)) for _ in range(unknowns - terminals)])

# The model's own Jacobian and currents over its 18 unknowns: rows and columns sum to zero.
inner = rng.normal(size=(unknowns, unknowns))
inner -= inner.mean(axis=0)
inner -= inner.mean(axis=1, keepdims=True)
flow = rng.normal(size=unknowns)
flow -= flow.mean()

# Today: every output is staged, and assembly adds each of them into the terminal's slot.
merge = np.zeros((terminals, unknowns))
merge[root, np.arange(unknowns)] = 1
full, full_flow = merge @ inner @ merge.T, merge @ flow

# Root staging: the kernel sums a root's rows itself and stores 3 x 3 partials and 3 currents.
free, reference = [0, 1, 3], 2
kernel, kernel_flow = full[np.ix_(free, free)], full_flow[free]
back = np.zeros((terminals, 3))
back[free, range(3)] = 1
back[reference] = -1
assert np.allclose(back @ kernel @ back.T, full, atol=1e-12)
assert np.allclose(back @ kernel_flow, full_flow, atol=1e-12)
print(f"outputs a transistor: conductances {unknowns ** 2} at most, {terminals ** 2} by root, {kernel.size} against a reference")

# A small net: 6 nodes, node 0 held at 1.8 V by a source. Full MNA against elimination.
nodes, supply = 6, 1.8
conductance = np.diag(rng.uniform(1, 2, nodes))
injected = rng.normal(size=nodes)
for _ in range(5):
    pins = rng.choice(nodes, terminals, replace=False)
    stamp = full + 20 * np.eye(terminals) - 5  # made diagonally dominant so the toy system is well posed
    conductance[np.ix_(pins, pins)] += stamp
mna = np.block([[conductance, np.eye(nodes)[:, :1]], [np.eye(nodes)[:1], np.zeros((1, 1))]])
direct = np.linalg.solve(mna, np.append(injected, supply))

rest = np.arange(1, nodes)  # the source's node and branch leave the system
kept = np.linalg.solve(conductance[np.ix_(rest, rest)], injected[rest] - conductance[rest, 0] * supply)
branch = injected[0] - conductance[0, 0] * supply - conductance[0, rest] @ kept  # still computed: ngspice tests it
assert np.allclose(direct[1:nodes], kept, atol=1e-12)
assert np.isclose(direct[nodes], branch, atol=1e-10)
print(f"system {mna.shape[0]} unknowns, {len(rest)} once the source is eliminated; branch current kept for the test: {branch:.6f}")
