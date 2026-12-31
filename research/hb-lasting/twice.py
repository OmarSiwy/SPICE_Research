#!/usr/bin/env python3
"""How many rows of stages, each of which hears the one before alone, Arnoldi accuses of growing: they last, by construction, whatever their gains.
python3 twice.py [rows]: from one start with a tolerance of 0.1 of the value's distance from one, of 1e-9 and a state scaled by the root of its
capacitance, and from two starts that have to agree, as `src/analysis/periodic/lasting.zig` does (DECISIONS P25). Needs numpy."""
import sys

import numpy as np

STEPS, LOOKED, MOST = 65, 2.5e-4, 16


def row(random):
    """The map of one period of a row of 2 to 11 stages, by the trapezoid, and the root of its capacitances. Half of the rows have equal rates."""
    count = random.integers(2, 12)
    farads = 10 ** random.uniform(-15, -7, count)
    rates = 10 ** random.uniform(-4, 4, count) if random.random() < 0.5 else np.full(count, 10 ** random.uniform(-3, 1))
    siemens = np.diag(rates * farads)
    for stage in range(1, count):
        siemens[stage, random.integers(0, stage) if random.random() < 0.3 else stage - 1] = -rates[stage] * farads[stage] * 10 ** random.uniform(-1, 3)
    weight, charge = 2 * STEPS, np.diag(farads)
    step = 2 * weight * charge @ np.linalg.inv(siemens + weight * charge) - np.eye(count)
    return np.linalg.matrix_power(step, STEPS), np.sqrt(farads)


def largest(product, seed, tolerance):
    """The largest value over one that Arnoldi settles on from the start `seed`, or None."""
    size = len(product)
    start = np.random.default_rng(seed).standard_normal(size)
    basis, h = [start / np.linalg.norm(start)], np.zeros((MOST + 1, MOST))
    for k in range(min(MOST, size)):
        push = product @ basis[k]
        for _ in range(2):
            for i, other in enumerate(basis):
                share = other @ push
                h[i, k] += share
                push = push - share * other
        h[k + 1, k] = np.linalg.norm(push)
        values, vectors = np.linalg.eig(h[: k + 1, : k + 1])
        at = np.argmax(np.abs(values))
        over, lacks = abs(values[at]) - 1, h[k + 1, k] * abs(vectors[k, at])
        closed = h[k + 1, k] <= 1e-12 * np.linalg.norm(h[: k + 1, : k + 1])
        if over > LOOKED and (closed or lacks <= tolerance * over):
            return complex(values[at].real, abs(values[at].imag))
        if closed or k and over <= LOOKED and lacks <= 0.1 * max(abs(over), LOOKED):
            return None
        basis.append(push / h[k + 1, k])
    return None


if __name__ == "__main__":
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
    random = np.random.default_rng(5)
    once = scaled = twice = asked = 0
    for product, root in (row(random) for _ in range(count)):
        if not np.isfinite(product).all():
            continue
        asked += 1
        once += largest(product, 7, 0.1) is not None
        scaled += largest(product / root[:, None] * root[None], 7, 1e-9) is not None
        first, second = largest(product, 7, 1e-5), largest(product, 8, 1e-5)
        twice += first is not None and second is not None and abs(first - second) <= 1e-4 * (abs(second) - 1)
    print(f"{asked} rows that last; accused from one start {once}, scaled and to 1e-9 {scaled}, from two that agree {twice}")
    sys.exit(twice > 0)
