#!/usr/bin/env python3
"""One harness for every sampling idea of the batch: estimators against a known answer, then on real BSIM4 (mismatch.cpp).

    TESTBED_DATA=<folder with build/libmismatch.so> python3 estimators.py known | offset <units> <runs> | ring <runs> <replicates> | rate <parts of 65,536> | tail

`known`: a quadratic function whose mean, variance and tail are exact: every estimator must agree within its own error.
`offset`, `ring`: mean and sigma of an amplifier's offset (10 and 120 parameters) and of a ring's period (20).
`tail`: the failure rate of an SRAM write, one state (one failure region) and either state (two).

Gain: how many times fewer simulated runs than plain sampling for the same mean square error, pilots, gradients and
searches counted as runs. A run is a full Newton solve; chord passes are counted as passes over the passes of a solve.

Kill lines, from the verdicts, written before the first run of this file:
  r3-X4, D-R16  scrambled Sobol: under 2x at 1,024 runs, or (D-R16) under 3x on 100 parameters or more
  R3-X4o        ordering by sensitivity: not better than plain order by 1.2x on 20 parameters or more
  r1-A5         linear control variate: under 5x on both the offset and the ring; its shift: under 5x on the tail
  r2-adj2       curvature along three directions: under 3x less variance than r1-A5
  r3-X5         quadratic surrogate as control variate: under 1.5x over r1-A5 at 1,024 runs on 20 parameters or more
  r4-Y2c        the same from functions of one parameter: under 1.5x over r1-A5 at 1,024 runs on 100 parameters or more
  cA13-pce      degree-two expansion alone: its error at 1,024 runs over that of r3-X5
  r2-B4         levels over chord passes: variance of level 2 over a quarter of level 1's, or no gain over r1-A5
  li-IS         mean shift found by search: under 100x at a rate near 3e-5, or off by over 3 of its own errors
  li-block      blockade: no better than li-IS where there are two regions
"""
import ctypes
import json
import math
import multiprocessing
import os
import sys

import numpy as np
from scipy.stats import norm, qmc

P = ctypes.POINTER(ctypes.c_double)
HERE = os.path.dirname(os.path.abspath(__file__))


def library():
    lib = ctypes.CDLL(os.path.join(os.environ["TESTBED_DATA"], "build", "libmismatch.so"))
    at = lambda x: x.ctypes.data_as(P)
    def ota(units):
        def f(x, passes=0):
            y = np.zeros(len(x))
            x = np.ascontiguousarray(x)
            lib.ota(units, ctypes.c_long(len(x)), at(x), passes, at(y))
            return y * 1e3
        return f
    def ring(x):
        y = np.zeros(len(x))
        x = np.ascontiguousarray(x)
        lib.ring(ctypes.c_long(len(x)), at(x), at(y), None)
        return y
    def write(x):
        y = np.zeros((len(x), 2))
        x = np.ascontiguousarray(x)
        lib.sram(ctypes.c_long(len(x)), at(x), at(y))
        return y[:, 0] * 1e3
    return ota, ring, write


class Problem:
    """`run(z)` for standard normal z; `chord(z, k)` if it has cheap passes, `passes`: what a full run costs in them."""

    def __init__(self, name, run, d, chord=None, passes=1.0):
        self.name, self.run, self.d, self.chord, self.passes = name, run, d, chord, passes

    def gradient(self, at=None, h=1e-3):
        at = np.zeros(self.d) if at is None else at
        z = np.vstack([at + h * np.eye(self.d), at - h * np.eye(self.d)])
        y = self.run(z)
        return (y[:self.d] - y[self.d:]) / (2 * h)


ADJOINT = 1         # runs a gradient costs with an adjoint or tangents on held factors


def draw(rng, n, d, how):
    if how == "plain":
        return rng.standard_normal((n, d))
    u = qmc.Sobol(d, scramble=True, seed=rng).random(n)
    return norm.ppf(np.clip(u, 1e-15, 1 - 1e-15))


# ---- moments: each returns (mean, second moment about zero) from about n runs ----

def direct(problem, rng, n, how, order=None):
    z = draw(rng, n, problem.d, how)
    if order is not None:
        ranked = np.empty_like(z)
        ranked[:, order] = z
        z = ranked
    y = problem.run(z)
    return y.mean(), (y ** 2).mean()


def with_control(problem, rng, n, how, surrogate, mean, second, used):
    """Unbiased whatever the surrogate: samples of the difference, its own moments known."""
    n = n - used
    if how == "sobol":
        n = 2 ** int(math.log2(n))
    z = draw(rng, n, problem.d, how)
    y, s = problem.run(z), surrogate(z)
    return mean + (y - s).mean(), second + (y ** 2 - s ** 2).mean()


def quadratic(c0, g, h):
    """c0 + g z + sum h (z^2 - 1), and its moments; h diagonal."""
    return (lambda z: c0 + z @ g + (z ** 2 - 1) @ h), c0, c0 ** 2 + g @ g + 2 * h @ h


def features(z, pairs):
    d = z.shape[1]
    parts = [np.ones((len(z), 1)), z, (z ** 2 - 1) / math.sqrt(2)]
    if pairs:
        i, j = np.triu_indices(d, 1)
        parts.append(z[:, i] * z[:, j])
    return np.hstack(parts)


def fitted(problem, rng, pilot, pairs):
    """Least squares on orthonormal polynomials: mean and second moment are its coefficients."""
    z = draw(rng, pilot, problem.d, "plain")
    c = np.linalg.lstsq(features(z, pairs), problem.run(z), rcond=None)[0]
    return (lambda x: features(x, pairs) @ c), c[0], c @ c


def levels(problem, rng, n, g, sign=1):
    """Linear model, then passes 1, 2, 3, then the full run; samples by variance and cost, in passes. `sign` -1: every
    lane starts where the linear model puts it, not at the nominal point (the repair tried)."""
    d, budget = problem.d, (n - ADJOINT) * problem.passes
    value = lambda k, z: z @ g if k == 0 else problem.chord(z, sign * k) if k < 4 else problem.run(z)
    cost = [1, 3, 5, 3 + problem.passes]
    pilot = [value(k + 1, z) - value(k, z) for k in range(4) for z in [rng.standard_normal((32, d))]]
    spread = np.array([p.std() for p in pilot]) + 1e-12
    budget -= 32 * sum(cost)
    share = spread / np.sqrt(cost)
    count = np.maximum(2, budget * share / (share * cost).sum()).astype(int)
    mean, second = 0.0, g @ g
    for k, m in enumerate(count):
        z = rng.standard_normal((m, d))
        a, b = value(k + 1, z), value(k, z)
        mean, second = mean + (a - b).mean(), second + (a ** 2 - b ** 2).mean()
    return mean, second


def moment_methods(problem, n):
    g = problem.gradient()
    order = np.argsort(-np.abs(g))
    linear = (lambda z: z @ g, 0.0, g @ g)
    # Curvature along the gradient and the two strongest parameters.
    basis = [g / np.linalg.norm(g)]
    for k in order[:2]:
        v = np.eye(problem.d)[k] - sum(b * b[k] for b in basis)
        if np.linalg.norm(v) > 1e-6:
            basis.append(v / np.linalg.norm(v))
    basis = np.array(basis)
    centre = problem.run(np.zeros((1, problem.d)))[0]
    bend = (problem.run(1.5 * basis) + problem.run(-1.5 * basis) - 2 * centre) / 2 / 1.5 ** 2
    curved = (lambda z: z @ g + ((z @ basis.T) ** 2 - 1) @ bend, 0.0, g @ g + 2 * bend @ bend)
    pairs_terms, own_terms = 1 + 2 * problem.d + problem.d * (problem.d - 1) // 2, 1 + 2 * problem.d
    out = {
        "plain": lambda r: direct(problem, r, n, "plain"),
        "Sobol (r3-X4, D-R16)": lambda r: direct(problem, r, n, "sobol"),
        "Sobol, strongest first (R3-X4o)": lambda r: direct(problem, r, n, "sobol", order),
        "linear control (r1-A5)": lambda r: with_control(problem, r, n, "plain", *linear, ADJOINT),
        "linear control + Sobol": lambda r: with_control(problem, r, n, "sobol", *linear, ADJOINT),
        "curved along 3 (r2-adj2)": lambda r: with_control(problem, r, n, "plain", *curved, ADJOINT + 7),
    }
    if 2 * own_terms < .6 * n:
        out["one-parameter fit as control (r4-Y2c)"] = lambda r: with_control(problem, r, n, "plain", *fitted(problem, r, 2 * own_terms, False), 2 * own_terms)
    if 1.5 * pairs_terms < .6 * n:
        k = int(1.5 * pairs_terms)
        out["quadratic fit as control (r3-X5)"] = lambda r: with_control(problem, r, n, "plain", *fitted(problem, r, k, True), k)
        out["quadratic fit alone (cA13-pce)"] = lambda r: fitted(problem, r, n, True)[1:]
    if problem.chord:
        out["levels over passes (r2-B4)"] = lambda r: levels(problem, r, n, g)
        out["the same from the linear start"] = lambda r: levels(problem, r, n, g, -1)
    return out


METHOD = None        # what the forked workers of `replicated` run


def one_replicate(seed):
    return METHOD(np.random.default_rng(seed))


def replicated(method, seeds):
    """One result a seed, on $JOBS processes: a seed gives the same result whatever their number."""
    global METHOD
    METHOD = method
    with multiprocessing.get_context("fork").Pool(int(os.environ.get("JOBS", 1))) as pool:
        return np.array(pool.map(one_replicate, seeds, chunksize=1))


def compare_moments(problem, truth, n, replicates=60):
    mean, second = truth
    sigma = math.sqrt(second - mean ** 2)
    base = None
    print(f"{problem.name}: {problem.d} parameters, {n} runs, truth mean {mean:.5g} sigma {sigma:.5g}")
    for name, method in moment_methods(problem, n).items():
        got = replicated(method, range(1000, 1000 + replicates))
        e_mean = got[:, 0] - mean
        e_sigma = np.sqrt(np.maximum(got[:, 1] - got[:, 0] ** 2, 0)) - sigma
        mse = np.array([(e_mean ** 2).mean(), (e_sigma ** 2).mean()])
        base = mse if base is None else base
        bias = [abs(e.mean()) / (e.std() / math.sqrt(replicates) + 1e-300) for e in (e_mean, e_sigma)]
        print(f"  {name:40s} gain: mean {base[0] / mse[0]:9.1f}x  sigma {base[1] / mse[1]:8.1f}x   bias over its error {bias[0]:.1f}, {bias[1]:.1f}", flush=True)
    if problem.chord:
        g, z = problem.gradient(), np.random.default_rng(5).standard_normal((4096, problem.d))
        for sign, name in ((1, "nominal"), (-1, "linear")):
            y = [z @ g] + [problem.chord(z, sign * k) for k in (1, 2, 3)] + [problem.run(z)]
            v = [np.var(b - a) for a, b in zip(y, y[1:])]
            print(f"  {name} start: variance of the levels over the output's:", " ".join(f"{a / np.var(y[-1]):.2e}" for a in v), f"; level 2 over level 1: {v[1] / v[0]:.2f}")


# ---- tails: each returns (estimate, runs) of P(margin < 0) ----

def search(problem, rng, start=None, rounds=15):
    """The most likely failure point: along the gradient to margin 0, again from there (Hasofer-Lind)."""
    z, used = np.zeros(problem.d) if start is None else start, 0
    for _ in range(rounds):
        y, g = problem.run(z[None])[0], problem.gradient(z)
        used += 1 + ADJOINT
        z, old = g * (g @ z - y) / (g @ g), z
        if np.linalg.norm(z) > 8:
            z *= 8 / np.linalg.norm(z)
        if np.linalg.norm(z - old) < .02:
            break
    return z, used


def shifted(problem, rng, n, centres, used):
    """Importance sampling from an equal mixture of unit normals at `centres`."""
    pick = rng.integers(len(centres), size=n)
    z = rng.standard_normal((n, problem.d)) + np.array(centres)[pick]
    weight = 1 / np.mean([np.exp(z @ c - .5 * c @ c) for c in centres], axis=0)
    return float(np.mean((problem.run(z) < 0) * weight)), n + used


def blockade(problem, rng, n, pilot=1000, tail=.03):
    """Train on a pilot, simulate only what a linear classifier puts near the tail, fit a generalised Pareto tail."""
    z = rng.standard_normal((pilot, problem.d))
    y = problem.run(z)
    c = np.linalg.lstsq(np.hstack([np.ones((pilot, 1)), z]), y, rcond=None)[0]
    limit, guard = np.quantile(y, tail), np.quantile(c[0] + z @ c[1:], 2 * tail)
    made, kept = 0, []
    while sum(map(len, kept)) < n - pilot:
        x = rng.standard_normal((200000, problem.d))
        made += len(x)
        kept.append(x[c[0] + x @ c[1:] < guard])
    x = np.vstack(kept)
    y = problem.run(x)
    excess = limit - y[y < limit]
    from scipy.stats import genpareto
    shape, _, scale = genpareto.fit(excess, floc=0)
    return float(len(excess) / made * genpareto.sf(limit, shape, 0, scale)), pilot + len(x)


def compare_tail(problem, truth, n, second=None, replicates=40):
    print(f"{problem.name}: {problem.d} parameters, truth {truth[0]:.4g} +- {truth[1]:.1g}, about {n} runs")
    g = problem.gradient()
    y0 = problem.run(np.zeros((1, problem.d)))[0]
    first = -y0 * g / (g @ g)
    found = lambda r: search(problem, r)
    methods = {
        "shift from the linear model (r1-A5)": lambda r: shifted(problem, r, n, [first], ADJOINT + 1),
        "shift found by search (li-IS)": lambda r: (lambda c, u: shifted(problem, r, n - u, [c], u))(*found(r)),
        "blockade (li-block)": lambda r: blockade(problem, r, n),
    }
    if second is not None:
        def both(r):
            a, u = found(r)                     # a cell's two sides are alike, so the second point needs no search of its own
            return shifted(problem, r, n - u, [a, second(a)], u)
        methods["shift to both regions"] = both
    for name, method in methods.items():
        got = replicated(method, range(2000, 2000 + replicates))
        error, runs = got[:, 0] - truth[0], got[:, 1].mean()
        plain = truth[0] * (1 - truth[0])       # variance a run of plain sampling
        print(f"  {name:40s} estimate {got[:, 0].mean():.4g}, relative error {math.sqrt((error ** 2).mean()) / truth[0]:.3f} at {runs:.0f} runs: {plain / runs / (error ** 2).mean():9.0f}x fewer; "
              f"bias {error.mean() / truth[0]:+.1%} ({abs(error.mean()) / (error.std() / math.sqrt(replicates)):.1f} of its error)", flush=True)


def reference(problem, total):
    """Mean and second moment from many plain runs, the linear part taken exactly."""
    g, parts = problem.gradient(), 64
    def part(rng):
        z = rng.standard_normal((total // parts, problem.d))
        y, s = problem.run(z), z @ g
        return (y - s).mean(), (y ** 2 - s ** 2).mean()
    mean, second = replicated(part, range(9000, 9000 + parts)).mean(0)
    return mean, g @ g + second


def main():
    what = sys.argv[1]
    if what == "known":
        rng = np.random.default_rng(0)
        d = 12
        g, a = rng.standard_normal(d), rng.standard_normal((d, d))
        h = .08 * (a + a.T) / 2
        f = lambda z: z @ g + .5 * np.einsum("ni,ij,nj->n", z, h, z)
        mean, variance = .5 * np.trace(h), g @ g + .5 * np.sum(h * h)
        chord = lambda z, k: z @ g + (1 - .3 ** abs(k)) * .5 * np.einsum("ni,ij,nj->n", z, h, z)
        compare_moments(Problem("quadratic", f, d, chord, 5), (mean, variance + mean ** 2), 512)
        line = Problem("plane at 4 sigma", lambda z: 4 * np.linalg.norm(g) + z @ g, d)
        compare_tail(line, (norm.sf(4), 0), 4000)
        near = Problem("two planes, 4 and 4.05 sigma", lambda z: np.linalg.norm(g) * np.minimum(4 + z @ g / np.linalg.norm(g), 4.05 - z @ g / np.linalg.norm(g)), d)
        compare_tail(near, (norm.sf(4) + norm.sf(4.05), 0), 4000, second=lambda c: -c)
        return
    ota, ring, write = library()
    if what.startswith("offset"):
        units, n = int(sys.argv[2]), int(sys.argv[3])
        scale = np.tile([.0075, .015], 5 * units) * math.sqrt(units)
        f = ota(units)
        problem = Problem(f"offset (mV), {units} units a transistor", lambda z: f(z * scale), 10 * units, lambda z, k: f(z * scale, k), 5)
        compare_moments(problem, reference(problem, 2 ** 20 // units), n)
    elif what == "ring":
        n, replicates = int(sys.argv[2]), int(sys.argv[3])
        scale = np.tile([.0075, .015], 10)
        nominal = ring(np.zeros((1, 20)))[0]
        problem = Problem("ring period (ps)", lambda z: ring(z * scale) - nominal, 20)
        compare_moments(problem, reference(problem, 2 ** 14), n, replicates)
    else:
        scale = .025
        one = Problem("SRAM write, one state (mV)", lambda z: write(z * scale), 12)
        mirror = np.r_[6:12, 0:6]
        two = Problem("SRAM write, either state (mV)", lambda z: np.minimum(write(z * scale), write(z[:, mirror] * scale)), 12)
        store = os.path.join(HERE, "logs", "sram_rate.json")
        if what == "rate":                          # plain sampling: the known answer of the tail
            def part(rng):
                z = rng.standard_normal((2 ** 16, 12))
                a, b = one.run(z) < 0, one.run(z[:, mirror]) < 0
                return len(z), a.sum() + b.sum(), (a | b).sum()
            runs, count, either = replicated(part, range(97, 97 + int(sys.argv[2]))).sum(0)
            json.dump({"runs": int(runs), "one": int(count), "either": int(either)}, open(store, "w"))
            return
        done = json.load(open(store))
        total = done["runs"]
        rate, rate_two = done["one"] / 2 / total, done["either"] / total
        compare_tail(one, (rate, math.sqrt(rate / 2 / total)), 4000)
        compare_tail(two, (rate_two, math.sqrt(rate_two / total)), 4000, second=lambda c: c[mirror])


if __name__ == "__main__":
    main()
