"""Mismatch by multilevel Monte Carlo over the chord iteration (B4): every lane iterates on the NOMINAL factor. Level 1 is
one pass minus the linear (adjoint) model, whose mean is known; level l is pass l minus pass l-1. Few lanes run deep,
and the telescope has no bias. A tail is reached by shifting the samples to the linear model's failure point.
Topic: 05-other-analyses.md. Sources: challengers A4, A5; v2 B4 (580x fewer passes). Command: python3 -I multilevel_monte_carlo.py"""
import numpy as np
VT, VDD = 25.852e-3, 5.0
NOMINAL = np.array([0.5, 2e-3, 100.0, 4e3, 1e3, 1e3])           # Vth, K, beta, RD, RE, RL
SIGMA = np.array([0.01, 4e-5, 10.0, 40.0, 10.0, 10.0])

def residual(x, p):
    """KCL of the shared example at DC with the inductor's 10 ohm; x is lanes by (vd, ve, vo)"""
    vd, ve, vo = x.T; vth, k, beta, rd, re, rl = p.T; ov = 1.0 - vth
    i = 1e-14 * (np.exp(np.minimum(vd - ve, 0.9) / VT) - 1)
    ID = k / 2 * ov**2 * (1 + 0.05 * vd)
    return np.array([(vd - VDD) / rd + ID + i / beta, ve / re - i * (1 + 1 / beta) + (ve - vo) / 10, (vo - ve) / 10 + vo / rl]).T

def jacobian(x, p, d=1e-7):
    return np.stack([(residual(x + d * e, p) - residual(x - d * e, p)) / (2 * d) for e in np.eye(3)], axis=2)

x0 = np.array([[3.592397, 2.892613, 2.863973]]); p0 = NOMINAL[None]
for _ in range(5): x0 = x0 - np.linalg.solve(jacobian(x0, p0), residual(x0, p0)[..., None])[..., 0]
factor = np.linalg.inv(jacobian(x0, p0)[0])                      # the one factor, shared by every lane
adjoint = factor[2]                                              # row of the output: one transposed solve
slope = np.array([-adjoint @ (residual(x0, p0 + d * 1e-4) - residual(x0, p0 - d * 1e-4))[0] / 2e-4 for d in np.diag(SIGMA)])

def levels(z, depth):
    """outputs of lanes z (standard normals) after 1 .. depth chord passes; no Jacobian, no factorisation"""
    p, x, y = NOMINAL + z * SIGMA, np.repeat(x0, len(z), axis=0), []
    for _ in range(depth): x = x - residual(x, p) @ factor.T; y.append(x[:, 2])
    return np.array(y)

rng = np.random.default_rng(7); y0 = x0[0, 2]
pilot = rng.standard_normal((4000, 6)); y = levels(pilot, 8); linear = y0 + pilot @ slope
difference = [y[0] - linear, y[1] - y[0], y[2] - y[1]]
variance = np.array([d.var() for d in difference]); cost = np.arange(1, 4)
print(f"std of the output {y[-1].std() * 1e3:.2f} mV; of the level differences", np.sqrt(variance))
plain = y[-1].var() * 3.83; multilevel = np.sqrt(variance * cost).sum()**2
print(f"passes for the same error of the mean: plain, at 3.83 Newton iterations a lane, {plain:.2e}, multilevel {multilevel:.2e}, {plain / multilevel:.0f}x fewer")
assert plain / multilevel > 300

# The estimator itself, unbiased against a large plain run.
lanes = (np.sqrt(variance / cost) / np.sqrt(variance / cost)[0] * 20000).astype(int) + 2
mean = y0
for level, count in enumerate(lanes):
    z = rng.standard_normal((count, 6)); v = levels(z, level + 1)
    mean += np.mean(v[level] - (v[level - 1] if level else y0 + z @ slope))
truth = levels(rng.standard_normal((400000, 6)), 8)[-1]
standard_error = truth.std() / np.sqrt(len(truth))
print(f"mean: multilevel {mean:.6f} V on {lanes} lanes, plain {truth.mean():.6f} +- {standard_error:.6f} V on {len(truth)}")
assert abs(mean - truth.mean()) < 4 * standard_error

# A 3-sigma tail from 2,000 shifted lanes, each weighted by the density ratio.
limit = y0 + 3 * np.linalg.norm(slope); shift = slope * 3 / np.linalg.norm(slope)
z = rng.standard_normal((2000, 6)) + shift; hit = levels(z, 8)[-1] > limit
weights = hit * np.exp(-z @ shift + shift @ shift / 2); tail, spread = weights.mean(), weights.std() / np.sqrt(len(z))
print(f"P(output > {limit:.4f} V): shifted {tail:.2e} +- {spread:.0e} on 2,000 lanes, plain {np.mean(truth > limit):.2e} on {len(truth)}")
assert abs(tail - np.mean(truth > limit)) < 4 * np.hypot(spread, np.sqrt(tail / len(truth)))
