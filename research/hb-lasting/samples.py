#!/usr/bin/env python3
"""What the matrices a balance ends with say of its period, by four rules beside each other: python3 samples.py <program with samples.patch> [part of a name]
Of every answer of ../balance-next/fooled.py's list that the check of P15 passes, the largest growth of a push in a period, as a natural logarithm:
exact for matrices that stand still from sample to sample (every state followed by its own exponential, the largest kept over 200 periods), by the trapezoid from
sample to sample, by the trapezoid with each step's own rate in place of what it makes of it (DECISIONS P25), by backward Euler; and the fastest pole about the period's mean. Needs numpy."""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile
import warnings

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "balance-next"))
warnings.filterwarnings("ignore")


def read(text):
    """`G` and `C` a sample, the rows with a charge and the time between two samples; None where no period was found."""
    dump = re.search(r"DUMP (\d+) (\d+) (\S+)\n(.*?)\nEND", text, re.S)
    if not dump:
        return None
    size, samples = int(dump[1]), int(dump[2])
    lines = [line.split() for line in dump[4].split("\n")]
    rows, starts, slots = (np.array(line[1:], int) for line in lines[1:4])
    conductance, capacitance = (np.array(line[1:], float).reshape(-1, samples) for line in lines[4:6])
    columns = np.repeat(np.arange(size), np.diff(starts))
    g, c = np.zeros((samples, size, size)), np.zeros((samples, size, size))
    g[:, rows, columns] = conductance.T
    c[:, rows[slots], columns[slots]] = capacitance.T
    charged = np.zeros(size, bool)
    charged[rows[slots]] = True
    return g, c, charged, float(dump[3]) / samples


def exact(g, c, step):
    """Every state of a sample goes on by its own exponential, and the charges are handed to the next sample."""
    maps = []
    for one, farads in zip(g, c):
        weight = 2 / step
        shares, vectors = np.linalg.eig(np.linalg.solve(one + weight * farads, farads))
        finite = np.abs(shares) * weight > 1e-9
        rates = np.where(finite, weight - 1 / np.where(finite, shares, 1), 0) * step
        most = max(rates.real[finite].max(), 0) if finite.any() else 0
        ahead = np.where(finite, np.exp(rates - most) / np.where(finite, shares, 1), 0)
        maps.append((most, (farads @ (vectors * ahead) @ np.linalg.inv(vectors) @ np.linalg.inv(one + weight * farads)).real))
    push, grown = c[0] @ np.random.default_rng(1).standard_normal(len(c[0])), []
    for _ in range(200):
        total = 0.0
        for most, product in maps:
            push = product @ (push / np.linalg.norm(push))
            total += most + np.log(np.linalg.norm(push))
        grown.append(total)
    return np.mean(grown[150:])


def marched(g, c, charged, step, euler=False):
    """The largest value of the map from sample to sample, and its logarithm with each step's own rate."""
    weight = (1 if euler else 2) / step
    product, scale = np.eye(len(charged)), 0.0
    for one, farads in zip(g, c):
        product = np.where(charged[:, None], (1 if euler else 2) * weight * farads @ np.linalg.solve(one + weight * farads, product) - (0 if euler else product), 0)
        size = np.abs(product).max()
        product, scale = product / size, scale + np.log(size)
    values, vectors = np.linalg.eig(product)
    at = np.argmax(np.abs(values))
    largest, push, corrected = scale + np.log(np.abs(values[at])), vectors[:, at], 0.0
    if euler or largest < 2.5e-4:
        return largest, largest
    for one, farads in zip(g, c):
        x = np.linalg.solve(one + weight * farads, push)
        charge = farads @ x
        toward = np.abs(x) * np.conj(charge) / np.maximum(np.abs(charge), 1e-300)
        rate = (toward @ (weight * charge - push)).real / (toward @ charge).real * step
        corrected += rate - np.log(np.abs((1 + rate / 2) / (1 - rate / 2)))
        push = 2 * weight * charge - push
        push /= np.linalg.norm(push)
    return largest, largest + corrected


def judged(case):
    name, deck, tone, count = case
    with tempfile.TemporaryDirectory() as folder:
        with open(f"{folder}/d.cir", "w") as file:
            file.write(f"t\n{deck}.options fold=0\n.hb {tone} {count}\n.end\n")
        told = subprocess.run([PROGRAM, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, text=True, timeout=600)
    said = told.stdout + told.stderr
    found = None if re.search("NOT COMPLETE|not kept|could not be compared", said) else read(said)
    if found is None:
        return None
    g, c, charged, step = found
    if not charged.any():
        return None
    shares = np.linalg.eigvals(np.linalg.solve(g.mean(0) + 2 / step * c.mean(0), c.mean(0)))
    shares = shares[np.abs(shares) * 2 / step > 1e-9]
    mean = ((2 / step - 1 / shares).real * step * len(g)).max() if len(shares) else -np.inf
    trapezoid, corrected = marched(g, c, charged, step)
    return name, exact(g, c, step), trapezoid, corrected, marched(g, c, charged, step, True)[0], mean


if __name__ == "__main__":
    PROGRAM, part = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else ""
    sys.argv[1:] = ["list", "-", PROGRAM]
    import fooled
    cases = [(f"{name}, {count}", deck, tone, count) for name, _, deck, tone, counts in fooled.every() for count in counts if part in name]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        rows = [row for row in pool.map(judged, cases) if row]
    print(f"{'':50} {'exact':>10} {'trapezoid':>10} {'own rates':>10} {'Euler':>10} {'mean':>10}")
    for name, *values in rows:
        print(f"{name:50} " + " ".join(f"{value:10.4g}" for value in values))
    grows = np.array([[value > 1e-3 for value in row[1:]] for row in rows])
    print(len(rows), "answers; another sign than the exact one:", dict(zip(("trapezoid", "own rates", "Euler", "mean"), (grows[:, 1:] != grows[:, :1]).sum(0).tolist())))
