#!/usr/bin/env python3
"""What an H100 should take, from the RTX 3070 alone, held against the two paid logs: model.py <folder of the logs of go.sh>.

A launch takes a part that falls with the processors, b / P, and a part a that does not (replay.sh on 46 to 8 processors).
a is a walk of one thread for the held product down, whose longest piece a rows' dump names, and memory for every other kernel.
On an H100: P 132 for 46, the memory's part by the bandwidth both reach, the walk as long as here, 1.2 us a launch of a graph.
Double precision, 1/64 here and 1/2 there, is not to be had from this card: the kernels it binds take what the first paid
run read for them, by element. The first log's kernels, waited for one by one, and both decks' whole waits are then compared."""
import collections
import os
import re
import sys

folder = sys.argv[1] + "/"
HERE = "/".join(__file__.split("/")[:-1]) + "/../core/paid/results/"
P, MEMORY, LAUNCH, WAIT = 132, 397 / 2600, 1.2, 7.0        # processors; GB/s reached, here measured, there by MT4G (2.5 TiB/s) and a margin; us
DOUBLE = {"bsim4va_bench_window", "rows", "sites", "solution", "close", "system", "place", "publish"}


def name_of(kernel, tag):
    index = int(tag.split()[0]) if tag else 0
    kernel = kernel.removeprefix("window_")
    if kernel == "held": return "held up" if index else "held down"
    if kernel in ("dots", "update"): return f"{kernel} {index}"
    if kernel == "right": return f"right {tag.split()[2]}"
    return kernel


def replayed(path):
    """by kernel: {processors: mean us}"""
    seen = collections.defaultdict(lambda: collections.defaultdict(list))
    for line in open(path):
        w = line.strip().split(",")
        if len(w) == 6: seen[name_of(w[0], w[1])][int(w[3])].append(float(w[4]))
    return {k: {p: sum(v) / len(v) for p, v in by.items()} for k, by in seen.items()}


def split(by):
    """a and b of a + b / P: b from the fewest processors, where nothing else binds; a what is left at 46."""
    few = sorted(by)[:2]
    b = max((by[few[0]] - by[few[1]]) / (1 / few[0] - 1 / few[1]), 0)
    whole = by[max(by)]
    return max(whole - b / max(by), 0), min(b, whole * max(by))


def launches(path):
    """by kernel: (launches, total us here) of a whole run, each waited for"""
    seen = collections.defaultdict(lambda: [0, 0.0])
    for line in open(path, errors="replace"):
        w = line.split()
        if len(w) == 8 and w[0] == "L":
            at = seen[name_of(w[1], f"{w[2]} stage {w[3]} held {w[4]}")]
            at[0] += 1; at[1] += int(w[7]) * 1e-3
    return seen


def there(kernel, parts, walk):
    a, b = parts
    return b / P + a * (walk if kernel == "held down" else MEMORY)


paid = open(HERE + "H100.txt").read().split("@ digital_pll_use lanes=12 runs=1 kernels=1")[1].split("@")[0]
paid = {k.removeprefix("window_"): float(us) for k, us in re.findall(r"^\s*(\w+)\s+\d+ launches\s+[\d.]+ ms\s+([\d.]+) us each", paid, re.M)}
pll = replayed(folder + "pll.csv")
mean = lambda by, kernel: {p: sum(v[p] for k, v in by.items() if k.split()[0] == kernel) / sum(k.split()[0] == kernel for k in by) for p in next(iter(by.values()))}
print("digital_pll_use, a launch waited for on the H100, us: read, by the model")
error = []
for kernel in ("held", "right", "correct", "apply", "dots", "update", "entries"):
    a, b = split(mean(pll, kernel))
    guess = a + b / P + WAIT                                                  # a small circuit's a is a walk in every kernel
    error.append(guess / paid[kernel] - 1)
    print(f"  {kernel:>8} {paid[kernel]:6.1f} {guess:6.1f} {100 * error[-1]:+5.0f}%")
print(f"  mean of the errors' sizes {100 * sum(map(abs, error)) / len(error):.0f}%")
for deck, log, replay, read in (("layout_rw", "launches.log", "rw.csv", 11.425), ("layout_100k", "launches-100k.log", "k100.csv", 1.529)):
    if not os.path.exists(folder + replay): print(deck, "has no replay yet"); continue
    by, run = replayed(folder + replay), launches(folder + log)
    size = 162890 / 4343
    total, table = 0.0, []
    for kernel, (count, us) in run.items():
        if kernel in DOUBLE:
            one = max(paid[kernel] - WAIT, 0.5) * size if kernel != "bsim4va_bench_window" else 162890 * 12 * 0.56e-3
            note = "by the first run"
        else:
            near = kernel if kernel in by else min((k for k in by if k.split()[0] == kernel.split()[0]), key=lambda k: abs(int(k.split()[1]) - int(kernel.split()[1])))
            grow = us / count / by[near][max(by[near])]                        # a run's launch over the recorded round's
            one = there(kernel, split(by[near]), 1.0) * grow
            note = ""
        total += count * (one + LAUNCH) * 1e-6
        table.append((count * (one + LAUNCH) * 1e-6, kernel.split()[0] if kernel.split()[0] in ("dots", "update", "right") else kernel, count, us * 1e-6))
    print(f"{deck}: the H100 waited {read:.2f} s, the model {total:.2f} ({100 * (total / read - 1):+.0f}%)")
    sums = collections.defaultdict(lambda: [0.0, 0, 0.0])
    for s, kernel, count, us in table: sums[kernel][0] += s; sums[kernel][1] += count; sums[kernel][2] += us
    for kernel, (s, count, us) in sorted(sums.items(), key=lambda x: -x[1][0]): print(f"  {kernel:>22} {count:6} launches: here {us:6.2f} s, there {s:5.2f} s")
