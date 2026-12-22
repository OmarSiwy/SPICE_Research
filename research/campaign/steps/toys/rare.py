#!/usr/bin/env python3
"""Rare failures with two regions of failure (lin-flows): how many circuit runs each sampler needs for 10% error.

    python3 -I rare.py

The circuit is stood in for by margins with a known answer in 12 parameters: failure when u . x > 4.2 or v . x > 4.4
(u, v at 80 degrees), or on a curved margin that touches neither (x0^2 / 8 + x1 > 5.2). Truth by integration.
  shift      B4's planned mean shift: one Gaussian moved to the most likely failure point (found by a search that is counted)
  mixture    cross-entropy: a mixture of Gaussians fitted in stages to the samples nearest failure
  subset     subset simulation: conditional levels, each a tenth of the one before, by Metropolis steps
No normalising flow is trained here.
Kill line, set before the first run: the learned samplers are dead if neither needs under half of the shift's runs for 10%
error at the 90th percentile of 60 repeats, or if the shift itself is within 10% of the truth.
"""
import numpy as np
from math import erfc, sqrt

D = 12
u = np.zeros(D); u[2] = 1
v = np.zeros(D); v[2], v[3] = np.cos(np.radians(80)), np.sin(np.radians(80))


def margin(x):                                     # over 0: failure
    return np.maximum(np.maximum(x @ u - 4.2, x @ v - 4.4), x[:, 0] ** 2 / 8 + x[:, 1] - 5.2)


def truth():
    q = lambda z: .5 * erfc(z / sqrt(2))
    s = np.linspace(-9, 9, 40001)
    p = np.exp(-s * s / 2) / sqrt(2 * np.pi)
    ds = s[1] - s[0]
    c, w = v[2], v[3]
    either = q(4.2) + np.sum(p * (s <= 4.2) * np.array([q((4.4 - c * a) / w) for a in s])) * ds
    curved = np.sum(p * np.array([q(5.2 - a * a / 8) for a in s])) * ds
    return 1 - (1 - either) * (1 - curved)


def ratio(x, centres, weights, spread):
    d = ((x[:, None, :] - centres[None]) ** 2 / spread ** 2).sum(2)
    return np.exp(-(x ** 2).sum(1) / 2) / (weights * np.exp(-d / 2) / np.prod(spread, axis=1)).sum(1)


def shift(rng, runs):
    x, used = np.zeros((1, D)), 0
    for _ in range(12):                             # gradient by differences: D + 1 runs a step
        m = margin(x)[0]
        g = np.array([(margin(x + 1e-3 * np.eye(D)[k])[0] - m) / 1e-3 for k in range(D)])
        used += D + 1
        x = ((g @ x[0] - m) / max(g @ g, 1e-12) * g)[None]
    n = max(runs - used, 10)
    s = x + rng.standard_normal((n, D))
    return np.mean((margin(s) > 0) * ratio(s, x, np.ones(1), np.ones((1, D))))


def mixture(rng, runs, parts=6):
    centres, weights, spread = rng.standard_normal((parts, D)) * .5, np.ones(parts) / parts, np.ones((parts, D)) * 1.3
    stage = runs // 8
    for _ in range(5):
        k = rng.choice(parts, stage, p=weights)
        x = centres[k] + spread[k] * rng.standard_normal((stage, D))
        m = margin(x)
        near = x[m >= min(0, np.quantile(m, .9))]
        w = ratio(near, centres, weights, spread)
        for _ in range(10):                         # weighted expectation and maximisation
            d = ((near[:, None, :] - centres[None]) ** 2 / spread ** 2).sum(2)
            r = weights * np.exp(-d / 2) / np.prod(spread, axis=1) + 1e-300
            r = r / r.sum(1, keepdims=True) * w[:, None]
            t = r.sum(0) + 1e-300
            centres = (r.T @ near) / t[:, None]
            spread = np.sqrt(np.maximum((r[:, :, None] * (near[:, None, :] - centres[None]) ** 2).sum(0) / t[:, None], .3))
            weights = np.maximum(t / t.sum(), .02)
            weights /= weights.sum()
    n = runs - 5 * stage
    k = rng.choice(parts, n, p=weights)
    x = centres[k] + spread[k] * rng.standard_normal((n, D))
    return np.mean((margin(x) > 0) * ratio(x, centres, weights, spread))


def subset(rng, runs):
    n = max(runs // 6, 20)
    x = rng.standard_normal((n, D))
    m, p = margin(x), 1.0
    for _ in range(12):
        limit = np.quantile(m, .9)
        if limit >= 0:
            return p * np.mean(m > 0)
        p *= .1
        seeds = np.nonzero(m > limit)[0]
        xs, ms = x[seeds], m[seeds]
        out, om = [], []
        while sum(map(len, om)) < n:
            step = .7 * xs + sqrt(1 - .49) * rng.standard_normal(xs.shape)
            mm = margin(step)
            keep = mm > limit
            xs, ms = np.where(keep[:, None], step, xs), np.where(keep, mm, ms)
            out.append(xs); om.append(ms)
        x, m = np.concatenate(out)[:n], np.concatenate(om)[:n]
    return p * np.mean(m > 0)


P = truth()
print(f"truth {P:.3e}; plain sampling needs {1.645 ** 2 / .01 / P:.1e} runs for 10%")
for name, method in (("shift", shift), ("mixture", mixture), ("subset", subset)):
    for runs in (1000, 4000, 16000, 64000):
        got = np.array([method(np.random.default_rng(k), runs) for k in range(60 if runs < 64000 else 20)])
        print(f"  {name:8s} {runs:6d} runs: mean {got.mean() / P:.2f} of the truth, 90th percentile of the error {np.quantile(np.abs(got / P - 1), .9) * 100:.0f}%", flush=True)
