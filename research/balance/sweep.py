#!/usr/bin/env python3
"""Trial F: one space of directions for all frequencies of a sweep. python3 -I sweep.py <circuit-spice built with dump.patch> [points a decade] [part of a name]
The engine's own `G_n` and `C_n` along the orbit of each deck of cases.py (the amplifier with 10 devices). The small signal about it is `J(w) = J0 + j w C`.
- each: GMRES a frequency behind the engine's two preconditioners (the mean by harmonics, one march from rest), to 1e-12 of the preconditioned right side.
- one: every direction ever used is kept with `J0 p` and `C p`, on one orthonormal basis of both, so that the best answer in their space at any frequency is a small
  least-squares problem and its residual (rows scaled) is known without a product. The frequency that is worst off is solved next, for what is missing alone, until none is over 1e-13.
Told: products with J for all frequencies, frequencies that were solved (each needs its two factors of all samples), directions kept, and the largest error of
an answer against a direct solve, over the largest unknown of its kind (volts, amperes), of both ways."""
import os
import re
import subprocess
import sys
import tempfile

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cases  # noqa: E402
import decks  # noqa: E402


def orbit(program, deck, tone):
    """`G[n, i, j]`, `C[n, i, j]` and the period of the last orbit that is linearised."""
    with tempfile.TemporaryDirectory() as folder:
        open(f"{folder}/d.cir", "w").write(f"trial\n{deck}.pac {tone} lin 1 1k 1k\n.end\n")
        text = subprocess.run([program, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, text=True, env={**os.environ, "BAL_ORBIT": "1"}).stderr
    last = text[text.rindex("ORBIT n="):].split("\nEND")[0].split("\n")
    n, samples, period = re.match(r"ORBIT n=(\d+) S=(\d+) period=(\S+)", last[0]).groups()
    n, samples = int(n), int(samples)
    planes = {"G": np.zeros((samples, n, n)), "C": np.zeros((samples, n, n))}
    for line in last[1:]:
        letter, row, column, *values = line.split()
        planes[letter][:, int(row), int(column)] += np.array(values, float)
    return planes["G"], planes["C"], float(period)


class Matrix:
    def __init__(self, g, c, period):
        self.g, self.c, self.samples, self.n = g, c, len(g), g.shape[1]
        self.w0, self.per_step = 2 * np.pi / period, len(g) / period
        self.k = np.fft.fftfreq(self.samples, 1 / self.samples)
        self.means = g.mean(axis=0), c.mean(axis=0)
        self.products = 0

    def charge(self, v):
        return np.einsum("nij,nj->ni", self.c, v)

    def at_rest(self, v):
        """`J0 v`: `G v + D C v`."""
        q = np.fft.fft(self.charge(v), axis=0)
        return np.einsum("nij,nj->ni", self.g, v) + np.fft.ifft(1j * self.w0 * self.k[:, None] * q, axis=0)

    def times(self, w, v):
        self.products += 1
        return self.at_rest(v) + 1j * w * self.charge(v)

    def factor(self, w):
        mean = self.means[0][None] + 1j * (w + self.k * self.w0)[:, None, None] * self.means[1][None]
        march = self.g + (1j * w + self.per_step) * self.c
        return np.linalg.inv(mean), np.linalg.inv(march)

    def precondition(self, w, factors, r):
        z = np.fft.ifft(np.einsum("nij,nj->ni", factors[0], np.fft.fft(r, axis=0)), axis=0)
        left = r - (self.at_rest(z) + 1j * w * self.charge(z))
        p = np.zeros_like(left)
        for n in range(self.samples):
            carried = left[n] + (self.per_step * self.c[n - 1] @ p[n - 1] if n else 0)
            p[n] = factors[1][n] @ carried
        return z + p

    def dense(self, w):
        size = self.n * self.samples
        d = np.fft.ifft(1j * self.w0 * self.k[:, None] * np.fft.fft(np.eye(self.samples), axis=0), axis=0)
        full = np.einsum("nm,mij->nimj", d, self.c).reshape(size, size).astype(complex)
        for n in range(self.samples):
            at = slice(n * self.n, (n + 1) * self.n)
            full[at, at] += self.g[n] + 1j * w * self.c[n]
        return full


def gmres(matrix, w, factors, right, stop):
    """The answer behind the preconditioners and the directions it used, until the preconditioned residual's norm is `stop`."""
    r = matrix.precondition(w, factors, right)
    beta = np.linalg.norm(r)
    basis, rows = [r / beta], np.zeros((200, 200), complex)
    for j in range(128):
        a = matrix.precondition(w, factors, matrix.times(w, basis[j]))
        for _ in range(2):
            for i, v in enumerate(basis):
                part = np.vdot(v, a)
                rows[i, j] += part
                a = a - part * v
        rows[j + 1, j] = np.linalg.norm(a)
        e = np.zeros(j + 2, complex)
        e[0] = beta
        y = np.linalg.lstsq(rows[:j + 2, :j + 1], e, rcond=None)[0]
        if np.linalg.norm(rows[:j + 2, :j + 1] @ y - e) <= stop:
            break
        basis.append(a / rows[j + 1, j])
    return sum(c * v for c, v in zip(y, basis)), basis[:j + 1]


def each(matrix, omegas, right):
    answers = []
    for w in omegas:
        factors = matrix.factor(w)
        answers.append(gmres(matrix, w, factors, right, 1e-12 * np.linalg.norm(matrix.precondition(w, factors, right)))[0])
    return answers


def one(matrix, omegas, right, limit=1e-13):
    size = right.size
    scale = 1 / np.maximum(np.abs(matrix.g).sum(axis=2) + matrix.w0 * np.abs(matrix.c).sum(axis=2), 1e-30)
    b = (scale * right).ravel()
    kept, images = np.zeros((size, 0), complex), np.zeros((size, 0), complex)
    q, r = np.zeros((size, 0), complex), np.zeros((0, 0), complex)
    solved = []
    while True:
        m = kept.shape[1]
        off, small = [], []
        for w in omegas:
            if m == 0:
                off.append(1.0)
                small.append(None)
                continue
            image = r[:, :m] + 1j * w * r[:, m:]
            y = np.linalg.lstsq(image, q.conj().T @ b, rcond=1e-15)[0]
            small.append(y)
            off.append(np.linalg.norm(b - q @ (image @ y)) / np.linalg.norm(b))
        worst = int(np.argmax([0 if w in solved else o for w, o in zip(omegas, off)]))
        if max(off) <= limit or len(solved) == len(omegas):
            return [(kept @ y).reshape(right.shape) for y in small], len(solved), m
        # The middle of the band first: it is in the middle of the logarithms.
        at = len(omegas) // 2 if m == 0 else worst
        w = omegas[at]
        solved.append(w)
        factors = matrix.factor(w)
        so_far = np.zeros_like(right) if m == 0 else (kept @ small[at]).reshape(right.shape)
        missing = right - (matrix.times(w, so_far) if m else 0)
        whole = np.linalg.norm(matrix.precondition(w, factors, right))
        _, directions = gmres(matrix, w, factors, missing, 1e-13 * whole)
        new = np.array([v.ravel() for v in directions]).T
        for _ in range(2):
            new = new - kept @ (kept.conj().T @ new)
            new = np.linalg.qr(new)[0]
        kept = np.hstack([kept, new])
        # `J0 p` and `C p` come with the products already made; here they are formed again and not counted.
        rests = np.array([(scale * matrix.at_rest(p.reshape(right.shape))).ravel() for p in kept.T]).T
        charges = np.array([(scale * matrix.charge(p.reshape(right.shape))).ravel() for p in kept.T]).T
        q, r = np.linalg.qr(np.hstack([rests, charges * matrix.w0]))
        r[:, kept.shape[1]:] /= matrix.w0


def worst_error(answers, truths):
    return max(float(np.abs(a - t).max() / np.abs(t).max()) for a, t in zip(answers, truths))


def main():
    points = int(sys.argv[2]) if len(sys.argv) > 2 else 10
    print(f"{'deck':22}{'n x S':>10}{'points':>7} | products, solved | one: products, solved, kept | ratio | errors: each, one")
    ratios = []
    for name, kind, deck, tone, _, source, output in cases.TABLE:
        if name == "amplifier 1000":
            name, deck = "amplifier 10", decks.sized(10)
        if name == "Gilbert cells, 50" or len(sys.argv) > 3 and sys.argv[3] not in name:
            continue
        g, c, period = orbit(sys.argv[1], deck, tone)
        matrix = Matrix(g, c, period)
        top = float(tone.replace("meg", "e6"))
        omegas = 2 * np.pi * np.geomspace(top / 1000, top * 10, 4 * points + 1)
        # The small signal stands in its source's own row, alike at every sample: a row with a one in one column and no charge (every source here stands on ground), in the order of the deck.
        right = np.zeros((matrix.samples, matrix.n), complex)
        named = [line.split()[0] for line in deck.split("\n") if line[:1] == "v"]
        rows = [row for row in range(matrix.n) if not np.abs(c[:, row]).any() and g[0, row, row] == 0 and set(np.abs(g[:, row]).ravel()) == {0.0, 1.0} and np.count_nonzero(g[0, row]) == 1]
        # A current source has two rows of the kind beside its own unknown, which stands behind every source's node.
        rows = sorted(sorted(rows, key=lambda row: np.flatnonzero(g[0, row])[0])[:len(named)])
        if len(rows) != len(named):
            raise ValueError(f"{name}: {len(rows)} rows for {len(named)} sources")
        right[:, rows[named.index(source)]] = 1
        separate = each(matrix, omegas, right)
        first, matrix.products = matrix.products, 0
        together, solved, kept = one(matrix, omegas, right)
        second = matrix.products
        some = range(0, len(omegas), max(1, len(omegas) // 10))
        truths = [np.linalg.solve(matrix.dense(omegas[i]), right.ravel()).reshape(right.shape) for i in some]
        ratios.append(second / first)
        print(f"{name:22}{matrix.n:5} x{matrix.samples:4}{len(omegas):7} | {first:5} {len(omegas):4} | {second:5} {solved:4} {kept:4} | {second / first:5.2f} | {worst_error([separate[i] for i in some], truths):.1e} {worst_error([together[i] for i in some], truths):.1e}", flush=True)
    print(f"products over today's: {np.median(ratios):.2f} on the median")


if __name__ == "__main__":
    main()
