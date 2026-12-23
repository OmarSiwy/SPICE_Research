#!/usr/bin/env python3
"""How much of what the assembly reads was written by another worker: today's cuts against one partition for all.

    python3 owners.py <decks> <case>...          a count over the circuit; no run, no time

A transistor's cells are written by the worker that evaluates it and read by the owners of its terminals' rows. Counted is the
share of (transistor, terminal) pairs whose row is not a source's or ground's and whose reader is not the writer. *Today*: the transistors of a
batch in the deck's order and the unknowns in the circuit's, each cut into equal stretches (`exec.Pool.blockOf`). *Parts*: the
unknowns cut by breadth-first halving from a far node, parts to workers in order, a transistor to the part that holds most of
its terminals. The halving stands in for the held factor's tree, whose cuts are better or as good; so the second number is an
upper bound for a partition worth the name. `most` is the busiest worker's share of the transistors over an equal one.
"""
import collections
import os
import sys


def read(path):
    fixed, cards, devices, edges, nodes = {"0", "gnd"}, {}, [], [], []
    for line in open(path):
        f = line.split()
        if not f:
            continue
        if f[0] == "node":
            nodes.append(f[1])
        elif f[0] == "m":
            devices.append((f[1], f[2:6]))
        elif f[0] in ("r", "c"):
            edges.append(f[1:3])
        elif f[0] in ("v", "vdc", "vpulse", "vpwl", "source"):
            fixed.add(f[1])
    return nodes, fixed, devices, edges


def halves(members, near, wanted, out, first=0):
    """`members` into `wanted` parts, a power of two, numbered from `first`."""
    if wanted == 1:
        for n in members:
            out[n] = first
        return
    inside, order, left = set(members), [], sorted(members)
    seen = set()
    for start in left:
        if start in seen:
            continue
        for again in (True, False):                     # from the far end of a first walk
            walk, reach = [start], {start}
            for n in walk:
                for m in sorted(near[n]):
                    if m in inside and m not in reach and m not in seen:
                        reach.add(m)
                        walk.append(m)
            if again:
                start = walk[-1]
        seen |= reach
        order += walk
    cut = len(order) // 2
    halves(order[:cut], near, wanted // 2, out, first)
    halves(order[cut:], near, wanted // 2, out, first + wanted // 2)


def main():
    decks, names = sys.argv[1], sys.argv[2:]
    print("| Case | Workers | Foreign reads today | with 16 parts | Busiest worker over an equal share |\n|---|---|---|---|---|")
    for case in names:
        nodes, fixed, devices, edges = read(os.path.join(decks, case + ".txt"))
        free = [n for n in nodes if n not in fixed]
        place = {n: k for k, n in enumerate(free)}
        near = collections.defaultdict(set)
        for ends in [[n for n in d[1]] for d in devices] + edges:
            ends = {place[n] for n in ends if n in place}
            for a in ends:
                near[a] |= ends - {a}
        part = [0] * len(free)
        halves(list(range(len(free))), near, 16, part)
        batches = collections.defaultdict(list)
        for card, ends in devices:
            batches[card].append([place[n] for n in ends if n in place])
        for workers in (2, 4, 8, 16):
            pairs = today = under = 0
            load = [0] * workers
            for members in batches.values():
                for k, ends in enumerate(members):
                    writer = k * workers // len(members)
                    votes = collections.Counter(part[n] for n in ends)
                    owner = (max(sorted(votes), key=votes.get) if votes else k % 16) * workers // 16
                    load[owner] += 1
                    for n in ends:
                        pairs += 1
                        today += n * workers // len(free) != writer
                        under += part[n] * workers // 16 != owner
            print(f"| `{case}` | {workers} | {today / pairs:.0%} | {under / pairs:.1%} | {max(load) * workers / len(devices):.2f} |", flush=True)


if __name__ == "__main__":
    main()
