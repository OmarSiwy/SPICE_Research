"""Pencils whose finite roots are known and whose count should be hard, as files for poles-driver, their roots beside them (KILL.md, C).
Use: hard.py <folder>   needs numpy."""
import sys, numpy as np
out = sys.argv[1]; rng = np.random.default_rng(7)

def write(name, A, B, want):
    n = len(A)
    with open(f"{out}/{name}.txt", "w") as f:
        f.write(f"PENCIL {n}\n" + "".join(f"{i} {j} {A[i, j]:.17e} {B[i, j]:.17e}\n" for i in range(n) for j in range(n) if A[i, j] or B[i, j]) + "END\n")
    np.savetxt(f"{out}/{name}.want", np.array([[z.real, z.imag] for z in want]).reshape(-1, 2), fmt="%.17e")

def hidden(D, E):
    """`L D U`, `L E U` with one more diagonal beside the unit ones, so that no block falls out."""
    n = len(D); L = np.eye(n) + np.diag(rng.uniform(.2, .5, n - 1), -1); U = np.eye(n) + np.diag(rng.uniform(.2, .5, n - 1), 1)
    return L @ D @ U, L @ E @ U

def chains(roots, length, count):
    """A diagonal of `s - root`, then `count` chains at infinity of `length`, which have no finite root."""
    m = len(roots); n = m + length * count; D = np.eye(n); E = np.zeros((n, n))
    for k, z in enumerate(sorted(roots, key=abs)): D[k, k] = -z; E[k, k] = 1
    for c in range(count):
        for k in range(length - 1): E[m + c * length + k, m + c * length + k + 1] = 1
    return hidden(D, E)

def least(A, B):
    """The smallest circle's radius as the search takes it (`scaled` in sparse_eigen.zig)."""
    r, c = abs(B).sum(1), abs(B).sum(0); whole = abs(A).sum() / abs(B).sum()
    r = 1 / np.sqrt(np.where(r > 0, r, abs(A).sum(1) / whole)); c = 1 / np.sqrt(np.where(c > 0, c, abs(A).sum(0) / whole)); a, b = (abs(M) * r[:, None] * c for M in (A, B))
    return (a.sum(0) / b.sum(0))[b.sum(0) > 0].min() * 1e-16

wide = -10. ** np.linspace(0, 8, 210)
for name, share in (("on", 0.), ("below", -1e-6), ("above", 1e-6), ("across", 2e-6)):
    A, B = chains(list(wide) + [-1e4] * 60, 1, 0); circle = least(A, B) * 10. ** np.round(np.log10(1e4 / least(A, B)))
    for _ in range(3):
        roots = list(wide) + list(-circle * (1 + share * (rng.uniform(-1, 1, 60) if name == "across" else np.linspace(.1, 1, 60)))); state = rng.bit_generator.state; A, B = chains(roots, 1, 0)
        circle = least(A, B) * 10. ** np.round(np.log10(1e4 / least(A, B)))
    write("edge_" + name, A, B, roots)
for length, count in ((2, 20), (5, 8), (20, 2)): write(f"chain{length}", *chains(list(wide), length, count), wide)
write("rootless", *chains([], 2, 125), [])
signs = np.concatenate([wide[:180], [1e3, 1e3, 2e5, 3e6, 3e6], [-50., -50.], [7e4]]); write("double_right", *chains(list(signs), 2, 15), signs)
# A farad that floats behind a nanosiemens on each side, beside a line of femtofarads and siemens.
n = 250; A = np.zeros((n, n)); B = np.zeros((n, n))
def two(M, i, j, v):
    for p, q, w in ((i, i, v), (j, j, v), (i, j, -v), (j, i, -v)):
        if p >= 0 and q >= 0: M[p, q] += w
for k in range(n - 2): two(A, k, k - 1, 1.); two(B, k, -1, 1e-15)
two(A, n - 2, 100, 1e-9); two(A, n - 1, 200, 1e-9); two(B, n - 2, n - 1, 1.)
k = np.arange(1, n - 1); line = -4e15 * np.sin((2 * k - 1) * np.pi / (4 * (n - 2) + 2)) ** 2
write("floating", A, B, list(line) + [-1 / (2e9 + 100 + 1)])  # the line's own to 1e-9, and two gigaohms with 100 ohm of line between them
