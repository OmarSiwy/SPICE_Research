#!/usr/bin/env python3
"""The small signals and the noise of a whole sweep, where the number of harmonics may have been chosen at some of its frequencies: linear circuits with a
moving switch and a filter behind it, whose answer is settled at one frequency and not at another.

Usage: python3 -I middle.py <circuit-spice> [<part of a circuit's name>]
A line a sweep: how far the noise and the sidebands from -3 to 3 of the output are off at the middle and at worst, over the noise and over the largest true
sideband at that frequency, the truth's own doubt, and what was said. `itself` chooses its harmonics; `100` is the same typed. Ends with the number of
answers off by over a hundredth anywhere without a word about the noise, about the sidebands, or about the period.

The truth has no harmonics in it: C x' + (jwC + G(t)) x = u over one period in time by TR-BDF2, 6,000 steps and finer at the clock's edges, x(0) = x(T). The
sidebands are the harmonics of x. The noise is the sum over the resistors of 4kT/R times the mean over the period of |p_a - p_b|^2, p the backward solution
for the output, which is the sum over all sidebands by Parseval. Its doubt is the same from half the steps. A transient of ngspice 47 with a tone of 250 kHz
agrees with it to 4.6e-4 on the 20 ns sampler and 5e-3 on the one of 3 ns. The rule must damp: the trapezoid rings on a node without a capacitor.
Tried on settled-harmonics 43cb2ba5, which asked at the middle alone, without the tank at 30 kHz: of the 36 answers it chose the harmonics of, ten silent,
four of them the pulse between the samples."""
import concurrent.futures
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from waves import Nothing, run, says  # noqa: E402

FOUR_KT = 4 * 1.380649e-23 * 300.15
CLOCK, PERIOD = 1e6, 1e-6
BANDS = range(-3, 4)
SWEEPS = ("dec 3 1 900k", "lin 9 1k 999k")


class Net:
    """R, C, L, a transconductance, and a switch that follows the clock and makes no noise; the clock is a pulse of delay, edges and width in ns. Both a deck and
    its matrices."""

    def __init__(self, clock):
        delay, edge, width = clock
        self.clock = [value * 1e-9 for value in clock]
        self.nodes, self.parts = {"0": -1}, []
        times = f"{delay}n {edge}n {edge}n {width}n 1u"
        self.deck = f"vck ck 0 pulse(0 1 {times})\nvkb kb 0 pulse(1 0 {times})\n"

    def add(self, kind, a, b, value, line):
        ends = [self.nodes.setdefault(name, len(self.nodes) - 1) for name in (a, b)]
        self.parts.append((kind, *ends, value))
        self.deck += f"{line.format(len(self.parts), a, b, f'{value:g}')}\n"
        return self

    def r(self, a, b, ohms):
        return self.add("r", a, b, ohms, "r{0} {1} {2} {3}")

    def c(self, a, b, farads):
        return self.add("c", a, b, farads, "c{0} {1} {2} {3}")

    def l(self, a, b, henries):
        return self.add("l", a, b, henries, "l{0} {1} {2} {3}")

    def g(self, out, at, siemens):
        return self.add("g", out, at, siemens, "g{0} 0 {1} {2} 0 {3}")

    def switch(self, a, b, siemens, off=False):
        return self.add("off" if off else "on", a, b, siemens, "b{0} {1} {2} i='v({1},{2})*{3}*v(" + ("kb" if off else "ck") + ")'")

    def tank(self, at, out, siemens, hertz, quality, ohms):
        turns = 2 * math.pi * hertz
        return self.g(out, at, siemens).r(out, "0", ohms).l(out, "0", ohms / quality / turns).c(out, "0", quality / ohms / turns)

    def summed(self, out, *pairs):
        self.r(out, "0", 1.0)
        for at, gain in pairs:
            self.g(out, at, gain)
        return self

    def matrices(self):
        """The charges, what stands still, what the clock moves and what its opposite moves."""
        nodes = len(self.nodes) - 1
        size = nodes + sum(kind == "l" for kind, *_ in self.parts)
        charge, still, on, off = (np.zeros((size, size)) for _ in range(4))
        branch = nodes
        for kind, a, b, value in self.parts:
            if kind == "g":
                still[a, b] -= value
            elif kind == "l":
                charge[branch, branch] = -value
                for end, sign in ((a, 1), (b, -1)):
                    if end >= 0:
                        still[end, branch] += sign
                        still[branch, end] += sign
                branch += 1
            else:
                into = {"r": still, "c": charge, "on": on, "off": off}[kind]
                value = 1 / value if kind == "r" else value
                for row, column, part in ((a, a, value), (b, b, value), (a, b, -value), (b, a, -value)):
                    if row >= 0 and column >= 0:
                        into[row, column] += part
        return charge, still, on, off

    def grid(self, steps):
        """The times of one period, on each of the clock's corners, and the clock at them."""
        delay, edge, width = self.clock
        corners = sorted({0, PERIOD, *(value % PERIOD for value in (delay, delay + edge, delay + edge + width, delay + 2 * edge + width))})
        parts = [np.linspace(a, b, max(steps // 15, int(steps * (b - a) / PERIOD)), endpoint=False) for a, b in zip(corners, corners[1:])]
        time = np.append(np.concatenate(parts), PERIOD)
        after = (time - delay) % PERIOD
        return time, np.interp(after, [0, edge, edge + width, 2 * edge + width, PERIOD], [0, 1, 1, 0, 0])


def periodic(charge, matrix, right, time, back):
    """The periodic solution of C x' + A(t) x = u, or of -C x' + A x = u backwards, at every time, for all frequencies at once; `matrix(step, share)` is A."""
    count, (many, size) = len(time), matrix(0, 0).shape[:2]
    gamma = 2 - math.sqrt(2)
    first, second, last = 1 / (gamma * (2 - gamma)), (1 - gamma) ** 2 / (gamma * (2 - gamma)), (1 - gamma) / (2 - gamma)
    state, over, steps = np.zeros((many, size, 1), complex), np.broadcast_to(np.eye(size, dtype=complex), (many, size, size)).copy(), []
    for step in range(count - 2, -1, -1) if back else range(count - 1):
        here, there, inside = (1, 0, 1 - gamma) if back else (0, 1, gamma)
        length = time[step + 1] - time[step]
        half = np.linalg.inv(charge / (gamma * length) + matrix(step, inside) / 2)
        half_state, half_right = half @ (charge / (gamma * length) - matrix(step, here) / 2), half @ right
        whole = np.linalg.inv(charge / (last * length) + matrix(step, there))
        by_state = whole @ (charge @ (first * half_state - second * np.eye(size))) / (last * length)
        by_right = whole @ (charge @ (first * half_right) / (last * length) + right)
        steps.append((step + there, by_state, by_right))
        state, over = by_state @ state + by_right, by_state @ over
    state = np.linalg.solve(np.eye(size) - over, state)
    waves = np.zeros((count, many, size), complex)
    waves[count - 1 if back else 0] = state[..., 0]
    for at, by_state, by_right in steps:
        state = by_state @ state + by_right
        waves[at] = state[..., 0]
    return waves


def truth(net, out, hertz, steps):
    """The noise of `out` per root hertz and its sidebands for one ampere into `in`, at every frequency."""
    charge, still, on, off = net.matrices()
    time, clock = net.grid(steps)
    turning = 2j * np.pi * np.asarray(hertz)[:, None, None] * charge + still

    def matrix(step, share):
        value = clock[step] + share * (clock[min(step + 1, len(clock) - 1)] - clock[step])
        return turning + on * value + off * (1 - value)

    unit = np.eye(len(charge))[None, :, :]
    backward = periodic(charge.T, lambda step, share: np.transpose(matrix(step, share), (0, 2, 1)), unit[:, :, [net.nodes[out]]], time, True)
    volts = np.concatenate([backward, np.zeros_like(backward[:, :, :1])], axis=2)
    noise = sum(FOUR_KT / ohms * np.trapezoid(np.abs(volts[:, :, a] - volts[:, :, b]) ** 2, time, axis=0) / PERIOD for kind, a, b, ohms in net.parts if kind == "r")
    forward = periodic(charge, matrix, unit[:, :, [net.nodes["in"]]], time, False)[:, :, net.nodes[out]]
    bands = np.array([np.trapezoid(forward * np.exp(-2j * np.pi * band * CLOCK * time)[:, None], time, axis=0) / PERIOD for band in BANDS])
    return np.sqrt(noise), bands


def sampler(clock):
    return Net(clock).r("in", "0", 1e3).switch("in", "h", 1e-2).c("h", "0", 10e-12).r("h", "0", 1e7)


WIDE, THIN, BETWEEN = (100, 10, 400), (100, 1, 20), (101.5, 0.5, 3)
CIRCUITS = [
    ("sampler", "h", sampler(WIDE)),
    ("sampler, clock high for 20 ns", "h", sampler(THIN)),
    ("sampler, clock high for 3 ns between the samples", "h", sampler(BETWEEN)),
    ("sampler, then a tank at 1 kHz", "o", sampler(WIDE).tank("h", "o", 1e-5, 1e3, 30, 1e5)),
    ("sampler of 20 ns, then a tank at 1 kHz", "o", sampler(THIN).tank("h", "o", 1e-5, 1e3, 30, 1e5)),
    ("sampler of 20 ns, then a tank at 30 kHz", "o", sampler(THIN).tank("h", "o", 1e-5, 3e4, 30, 1e5)),
    ("sampler of 20 ns, then a tank at 990 kHz", "o", sampler(THIN).tank("h", "o", 1e-3, 0.99e6, 100, 1e4)),
    ("tank at 1 kHz beside a sampler of 20 ns", "o", sampler(THIN).tank("z", "y", 1e-9, 1e3, 30, 1e7).r("z", "0", 1e3).summed("o", ("y", 1.0), ("h", 1.0))),
    ("chopper: switch, gain, switch, RC of 1 us", "o", Net(WIDE).r("in", "0", 1e3).switch("in", "a", 1e-2).switch("a", "0", 1e-2, True).c("a", "0", 1e-13).r("a", "0", 1e6)
        .g("b", "a", 1e-2).r("b", "0", 1e3).switch("b", "o", 1e-2).c("o", "0", 1e-9).r("o", "0", 1e4)),
    ("RC of 1 ms before a switch of 20 ns, summed with it", "o", Net(THIN).r("in", "0", 1e6).c("in", "0", 1e-9).g("m", "in", 1e-3).r("m", "0", 1e3).switch("m", "h", 1e-2)
        .c("h", "0", 1e-12).r("h", "0", 1e8).summed("o", ("in", 1.0), ("h", 1.0))),
]


def frequencies(sweep):
    kind, count, *ends = sweep.split()
    low, high = (float(end.replace("k", "e3")) for end in ends)
    if kind == "lin":
        return np.linspace(low, high, int(count))
    return low * 10 ** (np.arange(int(int(count) * math.log10(high / low) + 1e-9) + 1) / int(count))


def judge(circuit):
    name, out, net = circuit
    lines, silent = [name], 0
    for sweep in SWEEPS:
        hertz = frequencies(sweep)
        noise, bands = truth(net, out, hertz, 6000)
        rough_noise, rough_bands = truth(net, out, hertz, 3000)
        largest = np.abs(bands).max(0)
        doubt = max(np.abs(rough_noise / noise - 1).max(), (np.abs(rough_bands - bands).max(0) / largest).max())
        for label, cards in (("itself", f".pnoise v({out}) iin {sweep} 1meg\n.pac 1meg {sweep} 3"), ("100", f".hbnoise v({out}) iin {sweep} 1meg 100\n.hbac {sweep} 1meg 100")):
            plots, text = run(net.deck + "iin 0 in 0 ac 1\n", cards)
            said = says(text)
            noises = [(columns, rows) for _, columns, rows in plots if "onoise_spectrum" in columns]
            signals = [(columns, rows) for _, columns, rows in plots if f"v({out})_h0" in columns]
            if not noises or not signals:
                raise Nothing(f"{name}, {sweep}, {label}: {said or 'no plots'}")
            columns, rows = noises[0]
            if len(rows) != len(hertz) or np.abs(rows[:, 0].real / hertz - 1).max() > 1e-6:
                raise Nothing(f"{name}: other frequencies than {sweep}")
            offs = [np.abs(rows[:, columns.index("onoise_spectrum")].real / noise - 1)]
            columns, rows = signals[0]
            offs.append(np.abs(np.array([rows[:, columns.index(f"v({out})_h{band}")] for band in BANDS]) - bands).max(0) / largest)
            parts = []
            for what, word, off in (("noise", "noise", offs[0]), ("sidebands", "sideband", offs[1])):
                told = any(word in line or "a period that is not kept" in line for line in said)
                bad = off.max() > max(1e-2, doubt) and not told
                silent += bad
                parts.append(f"{what} {'SILENT' if bad else 'held  '} {off[len(off) // 2]:.1e} in the middle, {off.max():.1e} at {hertz[off.argmax()]:.4g} Hz")
            lines.append(f"   {sweep:14} {label:6} {'; '.join(parts)}; doubt {doubt:.0e}; says {said or 'nothing'}")
    return "\n".join(lines), int(silent)


if __name__ == "__main__":
    chosen = [circuit for circuit in CIRCUITS if len(sys.argv) < 3 or sys.argv[2] in circuit[0]]
    with concurrent.futures.ProcessPoolExecutor(4) as pool:
        told = list(pool.map(judge, chosen))
    print("\n".join(text for text, _ in told))
    sys.exit(sum(silent for _, silent in told) if told else "no circuit has that in its name")
