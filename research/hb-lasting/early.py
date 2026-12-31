#!/usr/bin/env python3
"""How often Arnoldi lets a value over one pass: python3 early.py [maps]
Maps of 3 to 8 states with one value over one by 0.01 to 10, the others under it, half of them near nothing, in a basis that is a little askew; and half as many without
that one, for the products they take. It may end once a share of the distance from one is open of the largest value found; or once a value over one, of which the
start held a share of what it holds of a state on the average, would have been seen: the start sent through the polynomial of the values found has the length of all
remainders multiplied, and such a value would have been stretched by the product of its distances from them. `src/analysis/periodic/lasting.zig` does the second, with 1e-4
(DECISIONS P25). Needs numpy."""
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


def asked(product, share, by_open):
    """The products taken, and whether a value over one was found."""
    size = len(product)
    start = np.random.default_rng(7).standard_normal(size)
    basis, h, length = [start / np.linalg.norm(start)], np.zeros((MOST + 1, MOST)), 1.0
    for k in range(min(MOST, size)):
        push = product @ basis[k]
        for _ in range(2):
            for i, other in enumerate(basis):
                part = other @ push
                h[i, k] += part
                push = push - part * other
        h[k + 1, k] = np.linalg.norm(push)
        length *= h[k + 1, k]
        values, vectors = np.linalg.eig(h[: k + 1, : k + 1])
        at = np.argmax(np.abs(values))
        over, lacks = abs(values[at]) - 1, h[k + 1, k] * abs(vectors[k, at])
        closed = h[k + 1, k] <= 1e-12 * np.linalg.norm(h[: k + 1, : k + 1])
        if over > LOOKED and (closed or lacks <= 1e-5 * over):
            return k + 1, True
        ends = k > 0 and lacks <= share * max(abs(over), LOOKED) if by_open else length <= share / np.sqrt(size) * np.prod(np.maximum(1 - np.abs(values), LOOKED))
        if closed or over <= LOOKED and ends:
            return k + 1, False
        basis.append(push / h[k + 1, k])
    return MOST, False


if __name__ == "__main__":
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 6000
    random = np.random.default_rng(3)
    growing, lasting = [drawn(random, True) for _ in range(count)], [drawn(random, False) for _ in range(count // 2)]
    for by_open, shares in ((True, (0.1, 1e-2, 1e-3, 1e-4)), (False, (1e-2, 1e-3, 1e-4))):
        for share in shares:
            missed = sum(not asked(product, share, by_open)[1] for product in growing)
            print(f"{'open' if by_open else 'held'} {share:g}: {missed} of {count} that grow pass; {np.mean([asked(product, share, by_open)[0] for product in lasting]):.2f} products where all last")
