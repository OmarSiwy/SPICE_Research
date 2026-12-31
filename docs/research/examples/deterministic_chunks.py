"""One worker and N workers give the same bytes: who may cut the range.

Shows: a sum cut into chunks of fixed cost and folded in chunk order has one
result for every worker count; the same sum cut by the worker count does not.
The cut may follow a measured cost per item (PLAN 1B), as long as it is a
function of the batch and never of the workers.
Topic: docs/research/12-planner-scheduler-and-tests.md
Source: src/base/exec/pool.zig, src/base/exec/run.zig; DECISIONS F6.
Run: python3 -I deterministic_chunks.py
"""
import random


def fold(values, cuts):
    partial = [0.0] * (len(cuts) - 1)
    for chunk in range(len(partial)):  # any worker, any order
        for value in values[cuts[chunk]:cuts[chunk + 1]]:
            partial[chunk] += value
    total = 0.0
    for value in partial:  # the caller, in chunk order
        total += value
    return total


def by_cost(count, ns_per_item, chunk_us):
    size = max(1, int(chunk_us * 1000 / ns_per_item))
    return list(range(0, count, size)) + [count]


def by_workers(count, workers):
    return [count * worker // workers for worker in range(workers + 1)]


def main():
    draw = random.Random(1)
    values = [draw.gauss(0, 1) * 10 ** draw.uniform(-9, 3) for _ in range(20_000)]
    counts = (1, 2, 4, 8, 16)

    # The cut follows the cost: 76 ns an item and 20 us a chunk give 263 items.
    cuts = by_cost(len(values), ns_per_item=76, chunk_us=20)
    assert cuts[1] == 263
    fixed = {fold(values, cuts) for _ in counts}
    moving = {fold(values, by_workers(len(values), workers)) for workers in counts}
    assert len(fixed) == 1
    assert len(moving) > 1
    print(f"cut by cost: 1 result; cut by workers: {len(moving)} results for {len(counts)} counts")


main()
