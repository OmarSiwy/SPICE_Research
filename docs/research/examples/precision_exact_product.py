"""An f64 matrix product from exact INT8 products (Ozaki scheme II, residues).

Shows   scale to K-bit integers, multiply modulo N coprime moduli of at most 256 (each product fits
        INT8 inputs and a 32-bit sum, so it is exact), rebuild by the Chinese remainder theorem, round
        once. The result does not depend on summation order; native f64's does.
Topic   ../09-toolchain-and-precision.md, ../verdicts/09a-precision-and-toolchain.md (B3)
Source  round 2's experiments2/x3a_ozaki.py; sources/lead/RESEARCH-challengers-v2.md section B3
Run     python3 -I precision_exact_product.py
"""
import math
from fractions import Fraction

import numpy as np

n, rng = 16, np.random.default_rng(0)
A, B = rng.uniform(-1, 1, (n, n)), rng.uniform(-1, 1, (n, n))
exact = [[sum(Fraction(A[i, k]) * Fraction(B[k, j]) for k in range(n)) for j in range(n)] for i in range(n)]
bound = np.abs(A) @ np.abs(B)


def units(C):
    """Worst error in units of 2^-53 of |A||B|."""
    return max(float(abs(Fraction(C[i, j]) - exact[i][j])) / bound[i, j] for i in range(n) for j in range(n)) * 2.0**53


def moduli(count):
    out, c = [], 256
    while len(out) < count:
        if all(math.gcd(c, m) == 1 for m in out):
            out.append(c)
        c -= 1
    return out


def product(A, B, count, order):
    ms = moduli(count)
    M = math.prod(ms)
    K = (M.bit_length() - 2 - math.ceil(math.log2(n))) // 2
    ea = np.ceil(np.log2(np.abs(A).max(1, keepdims=True)))
    eb = np.ceil(np.log2(np.abs(B).max(0, keepdims=True)))
    whole = np.vectorize(int, otypes=[object])
    Ai, Bi = whole(np.trunc(A * 2.0 ** (K - 1 - ea))), whole(np.trunc(B * 2.0 ** (K - 1 - eb)))
    total = np.zeros((n, n), dtype=object)
    for m in ms:
        a = ((Ai % m + m // 2) % m - m // 2).astype(np.int64)
        b = ((Bi % m + m // 2) % m - m // 2).astype(np.int64)
        assert max(np.abs(a).max(), np.abs(b).max()) <= 128 and n * 128 * 128 < 2**31
        r = (a[:, order] @ b[order]) % m                 # the tensor core's exact product
        rest = M // m
        total = total + whole(r) * (pow(rest % m, -1, m) * rest)
    total = total % M
    total = np.where(total > M // 2, total - M, total)
    return np.array([[float(Fraction(total[i, j]) * Fraction(2) ** int(ea[i, 0] + eb[0, j] - 2 * (K - 1)))
                      for j in range(n)] for i in range(n)])


native = units(A @ B)
forward, backward = np.arange(n), np.arange(n)[::-1]
for count in (10, 12, 14, 16):
    print(f"{count} INT8 products: error {units(product(A, B, count, forward)):9.2e} units; native f64 {native:.2f}")
C = product(A, B, 16, forward)
assert units(C) <= max(native, 1.0)
assert np.array_equal(C, product(A, B, 16, backward)), "an exact product has no order"
naive = lambda o: np.array([[sum(A[i, k] * B[k, j] for k in o) for j in range(n)] for i in range(n)])
assert not np.array_equal(naive(forward), naive(backward)), "f64 sums do"
print("16 products match native accuracy, in any order of summation\nPASS")
