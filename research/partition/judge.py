#!/usr/bin/env python3
"""The line of step 0 (README.md) on what `partition-count` wrote.

    python3 judge.py <folder> <case>...          reads <folder>/<case>.txt and .woken; prints markdown tables
"""
import collections
import os
import sys

import numpy as np

CARRY, WOKEN = 20.0, 105.0             # ns a transistor and pass; more where it wakes (../replay/README.md, prices)
DEVICE_MS, ROW_MS = 215.0, 488.0       # digital_pll with replay at af87d1b: evaluation and step charges; assembly and solve


def read(path):
    parts, rows, devices = 1, {}, []
    for line in open(path):
        f = line.split()
        if f[0] == "parts":
            parts = int(f[1])
        elif f[0] == "row":
            rows[int(f[1])] = tuple(map(int, f[2:5]))
        else:
            devices.append((int(f[1]), [int(v) for v in f[2:] if int(v) in rows]))
    return parts, rows, devices


def assign(parts, rows, devices):
    """a-timed's `lay_devices`: the part most of its nodes are in; the fuller parts hand over the least firm."""
    lists, loose = [[] for _ in range(parts)], []
    for k, (_, ends) in enumerate(devices):
        votes = collections.Counter(rows[n][0] for n in ends if rows[n][0] < parts)
        if not votes:
            loose.append(k)
            continue
        best = min(votes, key=lambda p: (-votes[p], p))
        lists[best].append((2 * votes[best] - sum(votes.values()), k))
    most = -(-len(devices) // parts)
    for members in lists:
        members.sort(key=lambda m: -m[0])
        loose += [k for _, k in members[most:]]
        del members[most:]
    size = [len(m) for m in lists]
    part = np.zeros(len(devices), int)
    for p, members in enumerate(lists):
        for _, k in members:
            part[k] = p
    for k in loose:
        p = size.index(min(size))
        part[k] = p
        size[p] += 1
    return part


def even(load):
    return load.max() * len(load) / load.sum()


def main():
    folder, names = sys.argv[1], sys.argv[2:]
    data = {name: read(os.path.join(folder, name + ".txt")) for name in names}
    _, rows, devices = read(os.path.join(folder, "digital_pll.txt"))
    weight = (DEVICE_MS / len(devices)) / (ROW_MS / sum(r[2] for r in rows.values()))
    print(f"A transistor weighs {weight:.1f} entries.\n")
    line, sleep = [], []
    for name in names:
        parts, rows, devices = data[name]
        part = assign(parts, rows, devices)
        order = {n: k for k, n in enumerate(sorted(rows))}
        words = np.fromfile(os.path.join(folder, name + ".woken"), np.uint32)
        ends = np.flatnonzero(words == 0xFFFFFFFF)
        passes = np.repeat(np.arange(len(ends)), np.diff(ends, prepend=-1) - 1)
        element = words[words != 0xFFFFFFFF].astype(int)
        device_of = {e: k for k, (e, _) in enumerate(devices) if e >= 0}
        lookup = np.array([device_of[e] for e in range(len(device_of))])
        woken = lookup[element]
        by_part = np.zeros((len(ends), parts))
        np.add.at(by_part, (passes, part[woken]), 1)
        tested = np.bincount(part[lookup], minlength=parts)
        cost = CARRY * tested[None, :] + WOKEN * by_part
        today_of = np.empty(len(devices), int)
        today_of[lookup] = np.arange(len(lookup))
        for workers in (2, 4, 8, 16):
            if workers > parts:
                continue
            owner = np.arange(parts) * workers // parts

            def foreign(owner):
                pairs = bad = 0
                for k, (_, nodes) in enumerate(devices):
                    for n in nodes:
                        pairs += 1
                        bad += owner[rows[n][1]] != owner[part[k]]
                return bad / pairs

            pairs = sum(len(nodes) for _, nodes in devices)
            before = sum(order[n] * workers // len(order) != k * workers // len(devices) for k, (_, nodes) in enumerate(devices) for n in nodes) / pairs
            count = np.bincount(owner[part], minlength=workers).astype(float)
            entries = np.zeros(workers)
            for node, own, stored in rows.values():
                entries[owner[own]] += stored
            both = weight * count + entries
            top = sum(r[0] >= parts for r in rows.values()) / len(rows)
            line.append(f"| `{name}` | {parts} | {top:.1%} | {workers} | {before:.0%} | **{foreign(owner):.1%}** | {even(count):.2f} | {even(entries):.2f} | {even(both):.2f} |")

            def dealt(owner, cost):
                load = np.zeros((len(cost), workers))
                for p in range(parts):
                    load[:, owner[p]] += cost[:, p]
                return load

            load = dealt(owner, cost)
            wakes = dealt(owner, by_part)
            stretch = np.zeros((len(ends), workers))
            np.add.at(stretch, (passes, today_of[woken] * workers // len(lookup)), WOKEN)
            stretch += CARRY * len(lookup) / workers
            pace = lambda l: l.max(1).sum() * workers / l.sum()
            # Whole parts dealt once more, the dearest of the first tenth first.
            tenth = max(1, len(cost) // 10)
            seen, fresh, sums = cost[:tenth].sum(0), np.zeros(parts, int), [0.0] * workers
            for p in sorted(range(parts), key=lambda p: -seen[p]):
                w = sums.index(min(sums))
                fresh[p] = w
                sums[w] += seen[p]
            again, still = dealt(fresh, cost[tenth:]), load[tenth:]
            sleep.append(f"| `{name}` | {workers} | {len(woken) / len(ends) / len(lookup):.1%} | {even(wakes.sum(0)):.2f} | {even(load.sum(0)):.2f} | {pace(stretch):.2f} | {pace(load):.2f} | {pace(still):.2f} | {pace(again):.2f} | {foreign(fresh):.1%} |")
    print("Foreign reads and the busiest worker over an equal share:\n\n| Case | Parts | Rows above them | Workers | Foreign today | with parts | Transistors | Entries | Both |\n|---|---|---|---|---|---|---|---|---|")
    print("\n".join(line))
    print("\nEvaluation where transistors sleep; the busiest worker over an equal share:\n\n| Case | Workers | Awake a pass | Woken, whole run | Cost, whole run | Cost pass by pass: stretches as today | parts | parts, after the first tenth | dealt again after it | foreign reads then |\n|---|---|---|---|---|---|---|---|---|---|")
    print("\n".join(sleep))


if __name__ == "__main__":
    main()
