"""X3a: emulating an f64 dense GEMM with narrow integer products (the Ozaki line), counted on this workload's shapes.
 Scheme I : slice A (row-scaled) and B (column-scaled) into k signed beta-bit integer matrices; products A_s B_t for s+t <= k+1
            are exact in a 32-bit accumulator; k(k+1)/2 narrow GEMMs.
 Scheme II: scale to K-bit integers, multiply modulo N pairwise-coprime moduli <= 256 (INT8 operands), rebuild by CRT; N narrow GEMMs.
Reference: exact integer arithmetic (Python ints). Error unit: max_ij |C - C_exact|_ij / (|A||B|)_ij, in units of u = 2^-53.
Matrices: uniform random; wide dynamic range (10^U(-6,6)); and real LU panels L21, U12 of the synthetic rail mesh.
Run: python3 -I x3a_ozaki.py
"""
import sys, os, math
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import numpy as np, scipy.linalg as la
from rails import build
U53 = 2.0 ** -53

def exact_ints(A):
    """A (f64) -> object array of Python ints and a shift E with A = ints * 2^-E exactly"""
    m, e = np.frexp(A); mi = (m * 2.0 ** 53).astype(np.int64); e = e.astype(np.int64) - 53
    E = int(-e[mi != 0].min()) if np.any(mi != 0) else 0
    out = np.empty(A.shape, dtype=object)
    for idx in np.ndindex(A.shape): out[idx] = (int(mi[idx]) << int(e[idx] + E)) if mi[idx] != 0 else 0
    return out, E
def exact_prod(A, B):
    Ai, Ea = exact_ints(A); Bi, Eb = exact_ints(B); return Ai.dot(Bi), Ea + Eb
def err_units(C, Cex, E, bound):
    worst = 0.0
    for idx in np.ndindex(C.shape):
        ci = exact_ints(np.array([C[idx]]))        # exact value of the f64 result
        from fractions import Fraction
        d = abs(Fraction(int(ci[0][0]), 1 << ci[1]) - Fraction(int(Cex[idx]), 1 << E))
        if bound[idx] > 0: worst = max(worst, float(d) / bound[idx])
    return worst / U53

def rowexp(M, axis):
    mx = np.max(np.abs(M), axis=axis, keepdims=True); return np.ceil(np.log2(np.where(mx > 0, mx, 1.0)))
def ozaki1(A, B, k, beta=7):
    ea = rowexp(A, 1); eb = rowexp(B, 0)
    ta = A * 2.0 ** -ea; tb = B * 2.0 ** -eb; As, Bs = [], []
    for s in range(k):
        ta = ta * 2.0 ** beta; ia = np.trunc(ta); ta -= ia; As.append(ia.astype(np.int64))
        tb = tb * 2.0 ** beta; ib = np.trunc(tb); tb -= ib; Bs.append(ib.astype(np.int64))
    n = A.shape[1]; assert n * (2 ** beta) ** 2 < 2 ** 31
    C = np.zeros((A.shape[0], B.shape[1])); nprod = 0
    for lvl in range(2 * k, 1, -1):                     # smallest terms first; s+t = lvl (1-based), keep s+t <= k+1
        if lvl > k + 1: continue
        acc = np.zeros(C.shape, dtype=np.int64)
        for s in range(1, k + 1):
            t = lvl - s
            if 1 <= t <= k: acc += As[s - 1] @ Bs[t - 1]; nprod += 1     # each product fits int32; their sum per level fits int64
        C += acc.astype(np.float64) * 2.0 ** (-beta * lvl)
    return C * 2.0 ** ea * 2.0 ** eb, nprod

def coprime_moduli(N):
    ms = []
    c = 256
    while len(ms) < N:
        if all(math.gcd(c, m) == 1 for m in ms): ms.append(c)
        c -= 1
    return ms
def ozaki2(A, B, N):
    ms = coprime_moduli(N); M = math.prod(ms); n = A.shape[1]
    K = (M.bit_length() - 2 - math.ceil(math.log2(n))) // 2                   # 2 n 2^K 2^K < M
    ea = rowexp(A, 1); eb = rowexp(B, 0)
    toint = np.vectorize(int, otypes=[object])
    Ai = toint(np.trunc(A * 2.0 ** (K - 1 - ea))); Bi = toint(np.trunc(B * 2.0 ** (K - 1 - eb)))   # exact; |.| < 2^(K-1)
    res = []
    for m in ms:
        a = ((Ai % m + m // 2) % m - m // 2).astype(np.int64); b = ((Bi % m + m // 2) % m - m // 2).astype(np.int64)      # symmetric residues, fit INT8
        assert np.abs(a).max() <= 128 and np.abs(b).max() <= 128
        res.append((a @ b) % m)                                                          # exact in int32 for n < 2^17
    C = np.empty(res[0].shape, dtype=object)
    Mi = [M // m for m in ms]; inv = [pow(Mi[i] % ms[i], -1, ms[i]) for i in range(N)]
    for idx in np.ndindex(C.shape):
        v = sum(int(res[i][idx]) * inv[i] % ms[i] * Mi[i] for i in range(N)) % M
        C[idx] = v - M if v > M // 2 else v
    from fractions import Fraction
    Cf = np.array([[float(Fraction(C[i, j], 1 << (2 * (K - 1))) * Fraction(2) ** int(ea[i, 0]) * Fraction(2) ** int(eb[0, j])) for j in range(C.shape[1])] for i in range(C.shape[0])])
    return Cf, K   # one correctly rounded conversion of the exact integer result

rng = np.random.default_rng(0); n = 48
mats = {}
mats['uniform(-1,1)'] = (rng.uniform(-1, 1, (n, n)), rng.uniform(-1, 1, (n, n)))
w = lambda: 10.0 ** rng.uniform(-6, 6, (n, n)) * rng.choice([-1, 1], (n, n))
mats['wide range 10^U(-6,6)'] = (w(), w())
import pymetis, scipy.sparse as sp
A_, Plin, isG = build(20, 20); iG = np.where(isG)[0]; Ps = sp.csr_matrix(Plin[iG][:, iG])      # 800-node rail block (two 20x20 meshes)
S_ = Ps + Ps.T; S_.setdiag(0); S_.eliminate_zeros()
perm = np.asarray(pymetis.nested_dissection(adjacency=[S_.indices[S_.indptr[i]:S_.indptr[i+1]] for i in range(S_.shape[0])])[0])
Lf = la.cholesky(Ps[perm][:, perm].toarray(), lower=True); N_ = Lf.shape[0]                    # nested-dissection order: the last columns are the top separators
Apan = np.ascontiguousarray(Lf[N_ - n:, N_ - 2 * n:N_ - n])
mats['rail-mesh top-front panel L21 L21^T (ND order)'] = (Apan, np.ascontiguousarray(Apan.T))
print(f'dense GEMM {n}x{n}x{n}; error in units of u=2^-53 relative to (|A||B|)_ij (native f64 GEMM is typically 1..sqrt(n) units)')
for nm, (A, B) in mats.items():
    Cex, E = exact_prod(A, B); bound = np.abs(A) @ np.abs(B)
    rngA = np.log2(np.abs(A[A != 0]).max() / np.abs(A[A != 0]).min()); zf = float(np.mean(A == 0))
    e_nat = err_units(A @ B, Cex, E, bound)
    print(f'\n[{nm}]  dynamic range of A: 2^{rngA:.0f};  zeros {zf:.0%};  native f64 GEMM error = {e_nat:.2f} u')
    line = '  scheme I  (7-bit slices): '
    k_ok = None
    for k in range(4, 15):
        C, nprod = ozaki1(A, B, k); e = err_units(C, Cex, E, bound); line += f'k={k}:{e:.1e}u/{nprod}p  '
        if k_ok is None and e <= max(e_nat, 1.0): k_ok = (k, nprod)
    print(line); print(f'     -> first k matching native accuracy: k={k_ok[0]}, {k_ok[1]} narrow GEMMs' if k_ok else '     -> not reached by k=14')
    line = '  scheme II (CRT, moduli<=256): '
    n_ok = None
    for N in range(10, 29, 2):
        C, K = ozaki2(A, B, N); e = err_units(C, Cex, E, bound); line += f'N={N}(K={K}):{e:.1e}u  '
        if n_ok is None and e <= max(e_nat, 1.0): n_ok = N
    print(line); print(f'     -> first N matching native accuracy: N={n_ok} narrow GEMMs' if n_ok else '     -> not reached by N=28')
print('\nmoduli used (largest pairwise coprime <= 256):', coprime_moduli(16))
