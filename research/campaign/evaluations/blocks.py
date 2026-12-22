#!/usr/bin/env python3
"""What the wave order and the memo of an operating point have to work with, counted on the decks (NG-Par, D-ST5, r5s-S4).

    blocks.py <case> ...        TESTBED_DATA as in own.py

A block is a strongly connected set of the free nodes (not held by a source): node a reads b when a device or resistor puts a
current into a that depends on b; a gate row carries no current at DC. A wave holds the blocks whose inputs are known.
`alike`: blocks that have an earlier one of the same equations with every boundary voltage within reltol and vntol in ngspice's
solution, which a memo would copy. Time a wave: blocks x their devices x iterations of a block's Newton x 80.5 ns, on 1 and
on 8 cores with one barrier of 0.65 us (prices.json); a block stays on one core.
"""
import collections
import os
import sys

import numpy as np

sys.setrecursionlimit(100000)
EVALUATION, BARRIER, NEWTON = 0.0805, 0.65, 5


def read(case):
    path = os.path.join(os.environ["TESTBED_DATA"], "cases", case)
    nodes, held, devices, wires = [], {"0"}, [], []
    for line in open(path + ".txt"):
        w = line.split()
        if w[0] == "node":
            nodes.append(w[1])
        elif w[0] in ("vdc", "vpulse"):
            held.add(w[2] if w[2] in nodes else w[1])
        elif w[0] == "m":
            devices.append(w[1:6])
        elif w[0] == "r":
            wires.append(w)
    answer = next((path + s for s in (".op", ".ngspice") if os.path.exists(path + s)))
    with open(answer, "rb") as f:
        _, columns = np.fromfile(f, np.int64, 2)
        volts = dict(zip(nodes, np.fromfile(f, count=columns + 1)[1:]))
    volts["0"] = 0.0
    return nodes, held, devices, wires, volts


def blocks_of(nodes, held, devices, wires):
    reads = collections.defaultdict(set)
    for card, d, g, s, b in devices:
        for row in (d, s):
            if row not in held:
                reads[row].update(n for n in (d, g, s, b) if n not in held and n != row)
    for w in wires:
        a, b = [n for n in w[1:] if n in nodes_set or n == "0"][:2]
        for row, other in ((a, b), (b, a)):
            if row not in held and other not in held:
                reads[row].add(other)
    index, low, stack, on, out, count = {}, {}, [], set(), [], [0]
    for root in nodes:                              # Tarjan, without recursion
        if root in held or root in index:
            continue
        work = [(root, iter(sorted(reads[root])))]
        index[root] = low[root] = count[0]
        count[0] += 1
        stack.append(root)
        on.add(root)
        while work:
            v, rest = work[-1]
            for u in rest:
                if u not in index:
                    index[u] = low[u] = count[0]
                    count[0] += 1
                    stack.append(u)
                    on.add(u)
                    work.append((u, iter(sorted(reads[u]))))
                    break
                if u in on:
                    low[v] = min(low[v], index[u])
            else:
                work.pop()
                if work:
                    low[work[-1][0]] = min(low[work[-1][0]], low[v])
                if low[v] == index[v]:
                    block = []
                    while True:
                        u = stack.pop()
                        on.discard(u)
                        block.append(u)
                        if u == v:
                            break
                    out.append(block)
    return out, reads


for case in sys.argv[1:]:
    nodes, held, devices, wires, volts = read(case)
    nodes_set = set(nodes)
    blocks, reads = blocks_of(nodes, held, devices, wires)
    of = {n: k for k, block in enumerate(blocks) for n in block}
    wave = []
    for block in blocks:                            # Tarjan gives a block after those it reads
        wave.append(1 + max((wave[of[u]] for n in block for u in reads[n] if of[u] != of[n]), default=-1))
    at = collections.defaultdict(set)
    for i, (card, d, g, s, b) in enumerate(devices):
        for row in (d, s):
            if row in of:
                at[of[row]].add(i)
    seen, alike, awake = collections.defaultdict(list), 0, 0
    size = [len(at[k]) for k in range(len(blocks))]
    for k, block in enumerate(blocks):
        name, equations, boundary = {}, [], []
        for i in sorted(at[k]):
            row = [devices[i][0]]
            for n in devices[i][1:]:
                if n not in name:
                    name[n] = len(name)
                    if of.get(n) != k:
                        boundary.append(volts[n])
                row.append((name[n], of.get(n) == k))
            equations.append(tuple(row))
        boundary = np.array(boundary)
        key = tuple(equations)
        if any(len(b) == len(boundary) and np.all(np.abs(b - boundary) <= 1e-3 * np.maximum(np.abs(b), np.abs(boundary)) + 1e-6) for b in seen[key]):
            alike += 1
        else:
            awake += size[k]
            if len(seen[key]) < 32:
                seen[key].append(boundary)
    waves = collections.Counter(wave)
    one = eight = 0.0
    for w in waves:
        work = sorted((max(1, size[k]) * NEWTON * EVALUATION for k in range(len(blocks)) if wave[k] == w), reverse=True)
        cores = [0.0] * 8
        for x in work:
            cores[cores.index(min(cores))] += x
        one += sum(work)
        eight += min(max(cores) + BARRIER, sum(work))
    print(f"{case:22s} {len(devices):6d} devices, {len(blocks):5d} blocks (largest {max(map(len, blocks))} nodes) in {len(waves):4d} waves, median {int(np.median(list(waves.values())))} blocks a wave | "
          f"{one:8.0f} us on one core, {one / eight:.2f}x on 8 | memo: {alike} blocks alike, devices to solve {sum(size)} -> {awake}: {sum(size) / max(1, awake):.1f}x", flush=True)
