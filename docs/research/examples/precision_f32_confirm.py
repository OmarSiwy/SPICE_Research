"""Where a narrow Jacobian changes no published bit: the iteration that only says "converged".

Shows   f32 derivatives on every iteration leave Newton's root alone but move the published iterate;
        f32 derivatives on the confirming iteration only, with an f64 redo when it says no, publish the
        same bits as f64 throughout unless a verdict flips.
Topic   ../09-toolchain-and-precision.md, ../verdicts/09a-precision-and-toolchain.md (ES-G4, ES-H2)
Source  sources/espice/14-precision.md, H2. The idea was argued there and never tested; this is a toy.
Run     python3 -I precision_f32_confirm.py
"""
import numpy as np

UT, G, C, H = 0.02585, 1e-3, 1e-12, 2e-12


def linearise(v, old, u, narrow):
    """Two diode nodes coupled by a resistor: residual in f64, Jacobian in f64 or rounded to f32."""
    e = np.exp(np.minimum(v / UT, 80.0))
    f = 1e-14 * (e - 1) + 1e-12 * v + C / H * (v - old)
    f[0] += G * (v[0] - u) + 3e-4 * (v[0] - v[1])
    f[1] += 3e-4 * (v[1] - v[0])
    J = np.diag(1e-14 / UT * e + 1e-12 + C / H)
    J += np.array([[G + 3e-4, -3e-4], [-3e-4, 3e-4]])
    return f, J.astype(np.float32).astype(np.float64) if narrow else J


def run(mode, steps=2000):
    """Returns the published points and the counts of wide, narrow and redone linearisations."""
    v, out = np.zeros(2), []
    wide = narrow = redone = 0
    for n in range(steps):
        old, u = v.copy(), 0.6 + 0.3 * np.sin(2 * np.pi * n / 400)
        for it in range(100):
            use = mode == "every" or (mode == "confirm" and it >= 1)
            f, J = linearise(v, old, u, use)
            dx = np.linalg.solve(J, -f)
            narrow, wide = narrow + use, wide + (not use)
            passed = it >= 1 and np.all(np.abs(dx) < 1e-3 * np.abs(v + dx) + 1e-6)
            if passed:
                break                                     # SPICE publishes the point it linearised at
            if mode == "confirm" and use:                 # not converged: this step must be a full f64 one
                f, J = linearise(v, old, u, False)
                dx = np.linalg.solve(J, -f)
                wide, redone = wide + 1, redone + 1
            v = v + np.clip(dx, -0.1, 0.1)
        out.append(v.copy())
    return np.array(out), wide, narrow, redone


ref, w0, _, _ = run("never")
every, w1, n1, _ = run("every")
confirm, w2, n2, r2 = run("confirm")
flips = int(np.any(confirm != ref, axis=1).sum())
print(f"f64 throughout: {w0} linearisations")
print(f"f32 on every iteration: {n1} narrow; {np.any(every != ref, axis=1).mean():.0%} of points move, worst {np.abs(every - ref).max():.1e} V")
print(f"f32 on the confirming iteration: {w2} wide, {n2} narrow, {r2} redone; points that move: {flips}")
assert np.any(every != ref) and np.abs(every - ref).max() < 1e-4
assert flips == 0 and np.array_equal(confirm, ref)
assert w2 < w0, "the lever must save wide work"
print("PASS")
