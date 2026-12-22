#!/usr/bin/env python3
"""How the devices left awake are handed out, from the lists of a real run (cA11-latency's `trace`) and prices.json.

    batches.py <case> <trace> ...     TESTBED_DATA as in own.py

D-RM2     whole blocks of eight in place (a block runs if one of its devices is awake) against a packed list, whose inputs
          and outputs move: 4 values in and 40 out at `move` ns each. Printed: the move that makes the two equal
NG-Batch  one fork and join a card of the circuit against one for all cards, on 16 workers, at a barrier of 0.92 us and at the
          20 us a sleeping pool costs (research/multicore, section 6)
CORE-COMPACT, ES-FBYP   eight rounds as the lanes of one launch: the share alive, and the card's time with all devices, with
          the live ones packed; D-ML4: the same work on 16 cores
"""
import collections
import json
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import price  # noqa: E402

p = price.Prices()
BARRIER, SLEEP, WORKERS = 0.92, 20.0, 16


def rounds(path, nodes):
    data = open(path, "rb").read()
    at = 0
    while at + 8 * nodes + 4 <= len(data):
        at += 8 * nodes
        n = int(np.frombuffer(data, np.int32, 1, at)[0])
        at += 4
        yield np.frombuffer(data, np.dtype([("i", "<i4"), ("r", "<f8")]), n, at)["i"]
        at += 12 * n


for case, trace in zip(sys.argv[1::2], sys.argv[2::2]):
    lines = [l.split() for l in open(os.path.join(os.environ["TESTBED_DATA"], "cases", case + ".txt"))]
    nodes = 1 + sum(l[0] == "node" for l in lines)
    cards = [l[1] for l in lines if l[0] == "m"]
    first, place, count = {}, [], collections.Counter()
    for c in cards:                                 # a device's place in its card's batch
        first.setdefault(c, len(first))
        place.append(count[c])
        count[c] += 1
    card, place = np.array([first[c] for c in cards]), np.array(place)
    D, kinds = len(cards), len(first)
    packed = in_place = moved = per_card = pooled = per_card_sleep = pooled_sleep = 0
    alive, live, lists = [], 0, 0
    for awake in rounds(trace, nodes):
        lists += 1
        n = np.bincount(card[awake], minlength=kinds)
        blocks = np.ceil(n / 8).astype(int)
        touched = len(np.unique(card[awake].astype(np.int64) * 10 ** 7 + place[awake] // 8))
        packed += blocks.sum()
        in_place += touched
        moved += len(awake)
        work = lambda b: math.ceil(b / WORKERS) * 8 * p.evaluation
        used = blocks[blocks > 0]
        per_card += sum(work(b) + BARRIER for b in used)
        per_card_sleep += sum(work(b) + SLEEP for b in used)
        pooled += work(blocks.sum()) + BARRIER * (len(used) > 0)
        pooled_sleep += work(blocks.sum()) + SLEEP * (len(used) > 0)
        alive.append(len(awake))
    groups = [sum(alive[k:k + 8]) for k in range(0, len(alive), 8)]
    launch, kernel = p.card["launch"], lambda n: price.kernel(p.card["kernel"], n)
    everything = sum(launch + kernel(8 * D) for _ in groups) / 1e3
    compact = sum(launch + kernel(g) for g in groups) / 1e3
    cores = sum(math.ceil(math.ceil(g / 8) / 16) * 8 * p.evaluation + BARRIER for g in groups) / 1e3
    values = 44
    print(f"{case:15s} {D} devices, {kinds} cards, {lists} rounds, {moved / lists:.0f} awake a round ({moved / lists / D:.1%}) | D-RM2: {packed / lists:.0f} packed blocks, {in_place / lists:.0f} in place; "
          f"packed lanes {moved / 8 / max(1, packed):.0%} full; equal when a value costs {(in_place - packed) * 8 * p.evaluation * 1e3 / max(1, moved) / values:.1f} ns to move | "
          f"NG-Batch on 16: {per_card / 1e3:.2f} ms a card at a time, {pooled / 1e3:.2f} ms pooled ({per_card / pooled:.2f}x); asleep {per_card_sleep / 1e3:.0f}, {pooled_sleep / 1e3:.0f} ms | "
          f"card, 8 lanes: {sum(alive) / lists / D:.1%} alive, all {everything:.2f} ms, packed {compact:.2f} ms ({everything / compact:.2f}x), 16 cores {cores:.2f} ms", flush=True)
