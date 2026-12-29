#!/usr/bin/env python3
"""How often Arnoldi lets a value over one pass because a smaller one looks settled first: python3 early.py [maps]
Maps of 3 to 8 states with one value over one by 0.01 to 10, the others under it, half of them near nothing, in a basis that is a little askew; and as many without
that one, for the products they take. `src/periodic/lasting.zig` has 1e-4 (DECISIONS P25). Needs numpy."""
import sys

import numpy as np

LOOKED, MOST = 2.5e-4, 16


def drawn(random, grows):
    count = random.integers(3, 9)
    values = random.uniform(-1, 1, count) * np.where(random.random(count) < 0.5, 1, 1e-3)
    if grows:
        values[0] = 1 + 10 ** random.uniform(-2, 1)
    askew = np.eye(count) + random.uniform(0, 0.5) * random.standard_normal((count, count))
    return askew @ np.diag(values) @ np.linalg.inv(askew)


def asked(product, open_share):
    """The products taken, and whether a value over one was found."""
    start = np.random.default_rng(7).standard_normal(len(product))
    basis, h = [start / np.linalg.norm(start)], np.zeros((MOST + 1, MOST))
    for k in range(min(MOST, len(product))):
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
        if over > LOOKED and (closed or lacks <= 1e-5 * over):
            return k + 1, True
        if closed or k and over <= LOOKED and lacks <= open_share * max(abs(over), LOOKED):
            return k + 1, False
        basis.append(push / h[k + 1, k])
    return MOST, False


if __name__ == "__main__":
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 4000
    random = np.random.default_rng(3)
    growing, lasting = [drawn(random, True) for _ in range(count)], [drawn(random, False) for _ in range(count)]
    for share in (0.1, 0.03, 1e-2, 1e-3, 1e-4):
        missed = sum(not asked(product, share)[1] for product in growing)
        print(f"open {share:g}: {missed} of {count} that grow pass; {np.mean([asked(product, share)[0] for product in lasting]):.2f} products where all last")
