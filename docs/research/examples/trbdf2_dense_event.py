"""The one-step integrator of the step machine (B5): TR-BDF2, its embedded error estimate, a crossing located on the
step's cubic dense output with no solve, and the defect that audits the interpolant. A driven RC and an LC tank.
Never solve jointly for the state and the crossing time (owner rule O-TI, US 8,437,988).
Topic: 04-transient-and-time.md. Sources: v2 B5; DECISIONS T8, T10, R5 to R7. Command: python3 -I trbdf2_dense_event.py"""
import numpy as np
G = 2 - np.sqrt(2)
KE = (-3 * G**2 + 4 * G - 2) / (12 * (2 - G))

def step(A, b, x, t, h):
    """one step of x' = A x + b(t); both stages have the same matrix I - (gamma h / 2) A. Returns x1, rates, estimate"""
    M = np.eye(len(x)) - G * h / 2 * A
    r0 = A @ x + b(t)
    xg = np.linalg.solve(M, x + G * h / 2 * (r0 + b(t + G * h))); rg = A @ xg + b(t + G * h)
    x1 = np.linalg.solve(M, (xg / (G * (2 - G)) - x * (1 - G)**2 / (G * (2 - G))) + (1 - G) / (2 - G) * h * b(t + h))
    r1 = A @ x1 + b(t + h)
    return x1, r0, r1, 2 * KE * h * (r0 / G - rg / (G * (1 - G)) + r1 / (1 - G))

def hermite(x0, x1, r0, r1, h, s):
    """value and slope of the cubic through both ends, s in [0, 1]"""
    d = x1 - x0
    value = x0 + s * (h * r0 + s * (3 * d - h * (2 * r0 + r1) + s * (-2 * d + h * (r0 + r1))))
    slope = r0 + s * (2 * (3 * d / h - 2 * r0 - r1) + 3 * s * (-2 * d / h + r0 + r1))
    return value, slope

# 1. Second order on an LC tank with a closed form.
w = 1e9; A = np.array([[-1e8, -w], [w, -1e8]]); none = lambda t: np.zeros(2)
def exact(t): return np.exp(-1e8 * t) * np.array([np.cos(w * t), np.sin(w * t)])
errors = []
for n in (100, 200, 400):
    x, h = np.array([1.0, 0.0]), 1e-8 / n
    for k in range(n): x = step(A, none, x, k * h, h)[0]
    errors.append(np.abs(x - exact(1e-8)).max())
print("error by halving the step:", errors, "ratios", errors[0] / errors[1], errors[1] / errors[2])
assert 3.7 < errors[1] / errors[2] < 4.3

# 2. L-stable: a mode a million times faster than the step dies in one step; the trapezoid only flips its sign.
stiff = step(np.array([[-1e15]]), lambda t: np.zeros(1), np.array([1.0]), 0.0, 1e-9)[0][0]
trap = (1 - 1e6 / 2) / (1 + 1e6 / 2)
print(f"stiff mode after one step: TR-BDF2 {stiff:.1e}, trapezoid {trap:.6f}")
assert abs(stiff) < 1e-4 and trap < -0.99

# 3. Events on the dense output: every zero crossing of the tank's voltage, located with no extra solve.
x, t, h, found, rejected, defects = np.array([1.0, 0.0]), 0.0, 2e-11, [], 0, []
while t < 1e-8:
    x1, r0, r1, est = step(A, none, x, t, h)
    ratio = np.abs(est / (1e-4 * np.maximum(np.abs(x), np.abs(x1)) + 1e-6)).max()
    if ratio > 1: rejected += 1; h *= 0.9 * ratio ** (-1 / 3); continue
    if x[0] * x1[0] < 0:
        lo, hi = 0.0, 1.0
        for _ in range(60):
            mid = (lo + hi) / 2
            lo, hi = (mid, hi) if hermite(x, x1, r0, r1, h, mid)[0][0] * x[0] > 0 else (lo, mid)
        found.append(t + lo * h)
    value, slope = hermite(x, x1, r0, r1, h, 0.2113248654)     # a Gauss point: the audit's residual there
    defects.append(np.abs(slope - A @ value).max() / np.abs(r0).max())
    x, t, h = x1, t + h, h * min(2.0, 0.9 * max(ratio, 1e-9) ** (-1 / 3))
truth = [(k + 0.5) * np.pi / w for k in range(len(found))]
late = np.abs(np.array(found) - truth).max()
print(f"{len(found)} crossings, worst time error {late:.1e} s, {rejected} steps rejected, worst defect {max(defects):.1e} of the rate")
assert len(found) == 3 and late < 3e-12 and max(defects) < 0.05
