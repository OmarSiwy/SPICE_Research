"""Requests as a graph: fixed waves against a ready queue, on N workers.

Shows: waves of longest prerequisite chains (what src/session/sched builds), the time
they lose when runs differ in length, and a queue keyed by wave and row that
starts work earlier. Both give the same bytes for any worker count, because a
row reads only its prerequisites and never a completion order.
Topic: docs/research/12-planner-scheduler-and-tests.md
Source: src/session/sched/schedule.zig; DECISIONS S2 (the queue was named, never built).
Run: python3 -I schedule_waves.py
"""
import hashlib
import heapq


def waves(prerequisites):
    level = []
    for row, needs in enumerate(prerequisites):
        assert all(p < row for p in needs)
        level.append(1 + max((level[p] for p in needs), default=-1))
    return level


def by_waves(cost, level, workers):
    """Every row of a wave ends before the next wave starts."""
    now, order = 0.0, []
    for wave in range(max(level) + 1):
        free = [now] * workers
        for row in [r for r in range(len(cost)) if level[r] == wave]:
            start = heapq.heappop(free)
            heapq.heappush(free, start + cost[row])
            order.append(row)
        now = max(free)
    return now, order


def by_queue(cost, prerequisites, level, workers):
    """A row starts when its prerequisites ended; ties by (wave, row)."""
    done, left = {}, set(range(len(cost)))
    free, order, running, now = workers, [], [], 0.0
    while left or running:
        ready = sorted((level[r], r) for r in left if all(p in done for p in prerequisites[r]))
        for _, row in ready[:free]:
            left.remove(row)
            order.append(row)
            heapq.heappush(running, (now + cost[row], row))
            free -= 1
        now, row = heapq.heappop(running)
        done[row], free = now, free + 1
    return now, order


def answers(prerequisites, order):
    """A row's bytes: its own index and its prerequisites' bytes, nothing else."""
    out = {}
    for row in order:
        text = str(row) + "".join(out[p] for p in prerequisites[row])
        out[row] = hashlib.sha256(text.encode()).hexdigest()
    return [out[row] for row in range(len(prerequisites))]


def main():
    # 8 operating points of very different length, each followed by its transient.
    n = 8
    prerequisites = [[] for _ in range(n)] + [[row] for row in range(n)]
    cost = [1, 1, 1, 1, 1, 1, 1, 9] + [10, 10, 10, 10, 10, 10, 10, 2]
    level = waves(prerequisites)
    assert level == [0] * n + [1] * n

    reference = answers(prerequisites, list(range(2 * n)))
    for workers in (1, 2, 8):
        slow, order_a = by_waves(cost, level, workers)
        fast, order_b = by_queue(cost, prerequisites, level, workers)
        assert answers(prerequisites, order_a) == answers(prerequisites, order_b) == reference
        assert fast <= slow
    # On 8 workers the slow operating point holds back seven transients.
    assert (slow, fast) == (19, 11)
    print(f"same bytes for 1, 2 and 8 workers; 8 workers: waves {slow}, queue {fast}")


main()
