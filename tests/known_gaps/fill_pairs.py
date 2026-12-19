#!/usr/bin/env python3
"""The oracle of `fillPairs` in linear.zig: the elimination game on a k by k five-point grid.

Prints, for k = 16, 24 and 32, the multiply-add pairs sum(c_j^2) under the natural order
and under a geometric nested dissection (separator last, recursive), and their ratio.
Expected output for k = 16: natural 60335, dissected 31000. Run with `python3 -I`.
"""


def grid(k):
    adjacency = [set() for _ in range(k * k)]
    for row in range(k):
        for column in range(k):
            at = row * k + column
            if column + 1 < k:
                adjacency[at].add(at + 1)
                adjacency[at + 1].add(at)
            if row + 1 < k:
                adjacency[at].add(at + k)
                adjacency[at + k].add(at)
    return adjacency


def pairs(adjacency, order):
    adjacency = [set(neighbours) for neighbours in adjacency]
    done = set()
    total = 0
    for v in order:
        neighbours = [u for u in adjacency[v] if u not in done]
        total += len(neighbours) ** 2
        for a in neighbours:
            for b in neighbours:
                if a != b:
                    adjacency[a].add(b)
        done.add(v)
    return total


def dissect(rows, columns, k, out):
    if len(rows) * len(columns) <= 4:
        out.extend(r * k + c for r in rows for c in columns)
        return
    if len(rows) >= len(columns):
        middle = len(rows) // 2
        dissect(rows[:middle], columns, k, out)
        dissect(rows[middle + 1:], columns, k, out)
        out.extend(rows[middle] * k + c for c in columns)
    else:
        middle = len(columns) // 2
        dissect(rows, columns[:middle], k, out)
        dissect(rows, columns[middle + 1:], k, out)
        out.extend(r * k + columns[middle] for r in rows)


if __name__ == "__main__":
    for k in (16, 24, 32):
        adjacency = grid(k)
        natural = pairs(adjacency, range(k * k))
        order = []
        dissect(list(range(k)), list(range(k)), k, order)
        assert sorted(order) == list(range(k * k))
        dissected = pairs(adjacency, order)
        print(k, natural, dissected, round(dissected / natural, 4))
