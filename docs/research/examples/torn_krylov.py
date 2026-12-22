#!/usr/bin/env python3
"""N2, the torn-Krylov solve: tear the supply meshes out, lump coupling capacitors in the cell block,
factor the mesh in single precision, and let flexible GMRES on the exact Jacobian repair both cuts.
Topic: ../07-large-and-post-layout.md   Source: ../sources/r3/netlists/REPORT.md (N2), ../sources/lead/RESEARCH-challengers-v2.md (B1)
Run:   python3 torn_krylov.py           (numpy only, dense factors stand in for the sparse ones)
Checks: the answer against a direct solve; g under 30 (past the bound a solver must take the direct factor).
"""
import numpy as np

def circuit(nx=9, ny=9, alpha=2e11, seed=1):
    """Cells on two nx by ny resistive meshes (rows r and s), each an output o and a 3-node RC wire to the next gate."""
    rng, nc, per = np.random.default_rng(seed), nx * ny, 6
    n = nc * per
    A = np.zeros((n, n)); coupling = np.zeros((n, n))
    def pair(M, i, j, g): M[i, i] += g; M[j, j] += g; M[i, j] -= g; M[j, i] -= g
    for c in range(nc):
        r, s, o, w = c * per, c * per + 1, c * per + 2, [c * per + 3 + k for k in range(3)]
        for f in (r, s):
            if (c + 1) % nx: pair(A, f, f + per, 5.0)
            if c + nx < nc: pair(A, f, f + nx * per, 5.0)
            A[f, f] += alpha * 20e-15 + (50.0 if c % 8 == 0 else 0.0)        # decoupling and pads
        gate = w[2] - per if c else w[2]
        on = rng.random()                                                     # switching, high or low
        states = (1e-3, 5e-5, 1e-3, 5e-5), (1e-4, 1e-3, 0, 1e-9), (0, 1e-9, 1e-4, 1e-3)
        gmp, gdp, gmn, gdn = states[(on > .15) + (on > .57)]
        for d, src, gm, gd in ((o, r, gmp, gdp), (o, s, gmn, gdn)):           # unsymmetric device stamps
            A[d, gate] += gm; A[d, d] += gd; A[d, src] -= gm + gd
            A[src, gate] -= gm; A[src, d] -= gd; A[src, src] += gm + gd
        prev = o
        for k in w: pair(A, prev, k, 1 / 50.0); A[k, k] += alpha * 0.5e-15; prev = k
        for c2 in ([c + 1] if (c + 1) % nx else []) + ([c + nx] if c + nx < nc else []):
            k = int(rng.integers(3)); pair(coupling, w[k], c2 * per + 3 + k, alpha * 0.3e-15)
    mesh = np.zeros(n, bool); mesh[0::per] = mesh[1::per] = True
    return A + coupling, coupling, mesh

def fgmres(apply, b, precondition, rtol=1e-10, most=45):
    V, Z, H, beta = [b / np.linalg.norm(b)], [], np.zeros((most + 1, most)), np.linalg.norm(b)
    for j in range(most):
        Z.append(precondition(V[j])); w = apply(Z[j])
        for i in range(j + 1): H[i, j] = V[i] @ w; w = w - H[i, j] * V[i]
        H[j + 1, j] = np.linalg.norm(w); V.append(w / H[j + 1, j])
        e = np.zeros(j + 2); e[0] = beta
        y = np.linalg.lstsq(H[:j + 2, :j + 1], e, rcond=None)[0]
        if np.linalg.norm(H[:j + 2, :j + 1] @ y - e) < rtol * beta: break
    return np.array(Z).T @ y, j + 1

A, coupling, mesh = circuit()
cells = ~mesh
# The preconditioner: [A_LL lumped, 0; A_GL, P_GG]. Lumping drops the off-diagonal of each coupling capacitor and
# keeps its diagonal, so the capacitance still loads both nodes (to ground).
lumped = A - (coupling - np.diag(np.diag(coupling)))
A_LL = np.linalg.inv(lumped[np.ix_(cells, cells)])                            # thin once mesh and coupling are gone
P_GG = np.linalg.inv(A[np.ix_(mesh, mesh)].astype(np.float32))                # single precision: a preconditioner only
A_GL = A[np.ix_(mesh, cells)]

def precondition(v):
    z = np.empty_like(v); z[cells] = A_LL @ v[cells]
    z[mesh] = P_GG @ (v[mesh] - A_GL @ z[cells]).astype(np.float32)
    return z

b = np.random.default_rng(0).normal(size=len(A)) * 1e-6
x, g = fgmres(lambda v: A @ v, b, precondition)
direct = np.linalg.solve(A, b)
error = np.abs(x - direct).max() / np.abs(direct).max()
print(f"unknowns {len(A)}, mesh {mesh.sum()}, Krylov steps g = {g}, error against direct {error:.1e}")
print(f"ESpice's rule: worth it only when pairs / nnz(L+U) > 2g + 4 = {2 * g + 4}")
assert g < 30 and error < 1e-8, "past the bound the solver must fall back to the direct factor"
