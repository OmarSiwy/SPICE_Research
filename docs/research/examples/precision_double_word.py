"""What a pair of f32 can and cannot do, and what a change since an f64 anchor does instead.

Shows   a pair of f32 carries about 45 bits for 9 to 20 operations an operation, never f64's bits; an f32
        change since an f64 anchor has an error proportional to the change, and never subtracts charges.
Topic   ../09-toolchain-and-precision.md, ../verdicts/09a-precision-and-toolchain.md (ES-DS, A3, B8)
Source  round 2's experiments2/x2_precision_eval.py; sources/espice/14-precision.md section 2
Run     python3 -I precision_double_word.py
"""
import numpy as np

f32, f64 = np.float32, np.float64


def two_sum(a, b):
    s = a + b
    t = s - a
    return s, (a - (s - t)) + (b - t)


def fast(a, b):
    s = a + b
    return s, b - (s - a)


def two_product(a, b):                                    # an FMA gives this error in one step
    p = a * b
    return p, (a.astype(f64) * b.astype(f64) - p.astype(f64)).astype(f32)


def pair(x):
    h = np.asarray(x, f64).astype(f32)
    return h, (x - h.astype(f64)).astype(f32)


def value(p):
    return p[0].astype(f64) + p[1].astype(f64)


def add(x, y):                                            # 20 operations
    sh, sl = two_sum(x[0], y[0])
    th, tl = two_sum(x[1], y[1])
    vh, vl = fast(sh, sl + th)
    return fast(vh, tl + vl)


def multiply(x, y):                                       # 9 operations with an FMA
    h, e = two_product(x[0], y[0])
    return fast(h, e + (x[0] * y[1] + x[1] * y[0]))


rng = np.random.default_rng(0)
a, b = rng.uniform(0.5, 2, 20000), rng.uniform(0.5, 2, 20000)
for name, got, want in (("product", value(multiply(pair(a), pair(b))), a * b), ("sum", value(add(pair(a), pair(b))), a + b)):
    err = np.max(np.abs(got - want) / want)
    same = np.mean(got == want)
    print(f"pair {name}: {-np.log2(err):.1f} bits, equal to f64 on {same:.1%} of inputs")
    assert 2.0**-48 < err < 2.0**-43 and same < 0.5

C0, q = 1e-7, lambda v: 1e-7 * (v + 0.05 * v * v)         # a 100 nF nonlinear charge
print("charge change over 1 ns, error as a current:")
for dv in (1e-3, 1e-6, 1e-9):
    v0 = 2.8754
    v1 = v0 + dv * (1 + rng.random(2000))
    d = v1 - v0
    exact = np.asarray(C0 * d.astype(np.longdouble) * (1 + 0.1 * np.longdouble(v0) + 0.05 * d.astype(np.longdouble)))
    err = lambda r: float(np.max(np.abs(r - exact))) / 1e-9
    s = d.astype(f32)
    narrow = f32(C0) * (s + f32(0.1 * v0) * s + f32(0.05) * s * s)
    wide = C0 * (d + 0.1 * v0 * d + 0.05 * d * d)
    print(f"  dv {dv:.0e}: f64 subtraction {err(q(v1) - q(v0)):.1e} A, f32 change {err(narrow):.1e} A, f64 change {err(wide):.1e} A")
    assert err(wide) < err(q(v1) - q(v0))
assert err(narrow) < err(q(v1) - q(v0)), "at 1 nV even the f32 change beats the f64 subtraction"
print("PASS")
