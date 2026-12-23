#!/usr/bin/env python3
"""Answers that neither simulator had a hand in, for the circuits small
enough to have one: a description in; its waveform on the watched nodes at
given times out, with how sure it is.

- `linear(description, times)`: a linear circuit whose free nodes each hold
  a capacitor, or a series RLC, under pulses. Between two corners of the
  sources the state equations have constant coefficients and a ramp for
  input, so one matrix exponential carries the state to any time.
- `collocation(description, times, step)`: any small circuit, by Radau IIA
  of three stages (fifth order, fixed steps) on the core's own charges and
  currents, which `vs-planes` prints. Its Newton, its Jacobians (central
  differences) and its steps are this file's.

Usage (after `./build.sh`): python3 exact.py    checks one against the other
"""
import os
import subprocess
import sys
import tempfile

import numpy as np
from scipy.linalg import expm

HERE = os.path.dirname(os.path.abspath(__file__))
PLANES = os.path.join(HERE, "zig-out", "release", "bin", "vs-planes")
# Radau IIA with three stages (Hairer and Wanner II, table IV.5.6).
R6 = np.sqrt(6.0)
NODES = np.array([(4 - R6) / 10, (4 + R6) / 10, 1.0])
WEIGHTS = np.array([[(88 - 7 * R6) / 360, (296 - 169 * R6) / 1800, (-2 + 3 * R6) / 225],
                    [(296 + 169 * R6) / 1800, (88 + 7 * R6) / 360, (-2 - 3 * R6) / 225],
                    [(16 - R6) / 36, (16 + R6) / 36, 1 / 9]])
NEWTON_MAX = 30


def pulse(values, time):
    """ngspice's pulse at `time`."""
    low, high, delay, rise, fall, width, period = values
    if time < delay:
        return low
    at = (time - delay) % period
    if at < rise:
        return low + (high - low) * at / rise
    if at < rise + width:
        return high
    if at < rise + width + fall:
        return high - (high - low) * (at - rise - width) / fall
    return low


def volts(description, time):
    """Every source's value at `time`, in table order."""
    return np.array([value if kind == "dc" else pulse(value, time) for _, _, _, (kind, value), _ in description.sources])


def corners(description):
    """The times at which some source changes its slope, with 0 and the end."""
    end = description.analysis[2]
    found = {0.0, end}
    for _, _, _, (kind, value), _ in description.sources:
        if kind != "pulse":
            continue
        _, _, delay, rise, fall, width, period = value
        for cycle in range(int(end / period) + 1):
            for offset in (0.0, rise, rise + width, rise + width + fall):
                found.add(delay + cycle * period + offset)
    return np.array(sorted(time for time in found if time <= end))


def state_equations(description):
    """`x' = A x + B u` and the watched nodes' positions in `x`."""
    driven = {plus: k for k, (_, plus, _, _, _) in enumerate(description.sources)}
    if description.inductors:
        # A series RLC: the coil's current, the capacitor's voltage.
        (_, _, ohms), (_, _, henries), (out, _, farads) = description.resistors[0], description.inductors[0], description.capacitors[0]
        a = np.array([[-ohms / henries, -1 / henries], [1 / farads, 0.0]])
        return a, np.array([[1 / henries], [0.0]]), {out: 1}
    free = [node for node in description.nodes if node not in driven]
    place = {node: k for k, node in enumerate(free)}
    capacitance = np.zeros(len(free))
    for node, other, farads in description.capacitors:
        assert other == "0"
        capacitance[place[node]] += farads
    assert (capacitance > 0).all()
    a, b = np.zeros((len(free), len(free))), np.zeros((len(free), len(driven)))
    for left, right, ohms in description.resistors:
        for node, other in ((left, right), (right, left)):
            if node not in place:
                continue
            a[place[node], place[node]] -= 1 / ohms
            if other in place:
                a[place[node], place[other]] += 1 / ohms
            elif other in driven:
                b[place[node], driven[other]] += 1 / ohms
    return a / capacitance[:, None], b / capacitance[:, None], place


def linear(description, times, slope=False):
    """The watched nodes at `times`, or their slopes (the left one at a corner): one row a time."""
    a, b, place = state_equations(description)
    n, m = a.shape[0], b.shape[1]
    # Augmented by the sources and their slopes: x' = A x + B u, u' = s, s' = 0.
    whole = np.zeros((n + 2 * m, n + 2 * m))
    whole[:n, :n], whole[:n, n:n + m], whole[n:n + m, n + m:] = a, b, np.eye(m)
    edges = corners(description)
    picked = [place[node] for node in description.watch]
    times = np.asarray(times, dtype=float)
    piece = np.clip(np.searchsorted(edges, times, side="left") - 1, 0, len(edges) - 2)
    out = np.zeros((len(times), len(picked)))
    state = np.linalg.solve(a, -b @ volts(description, 0.0))
    for index, (first, last) in enumerate(zip(edges, edges[1:])):
        # The ramp from two points inside the piece, so that a corner's own value is not asked for.
        near, far = first + 0.25 * (last - first), first + 0.75 * (last - first)
        ramp = (volts(description, far) - volts(description, near)) / (far - near)
        full = np.concatenate([state, volts(description, near) - ramp * (near - first), ramp])
        for row in np.flatnonzero(piece == index):
            x = expm(whole * (times[row] - first)) @ full
            out[row] = (whole @ x if slope else x)[picked]
        state = (expm(whole * (last - first)) @ full)[:n]
    return out


class Planes:
    """`vs-planes` on one description: `f(x, t)` and `q(x)`."""

    def __init__(self, description, work):
        path = os.path.join(work, "planes.txt")
        with open(path, "w") as handle:
            handle.write(description.core_text())
        self.description = description
        self.process = subprocess.Popen([PLANES, path], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        head = self.process.stdout.readline().split()
        self.count, self.names = int(head[1]), head[2:]
        assert len(self.names) == self.count

    def __call__(self, x, time):
        values = np.concatenate([volts(self.description, time), x])
        self.process.stdin.write(" ".join(repr(float(v)) for v in values) + "\n")
        self.process.stdin.flush()
        out = np.array(self.process.stdout.readline().split(), dtype=float)
        return out[:self.count], out[self.count:]

    def jacobians(self, x, time):
        """`df/dx` and `dq/dx` by central differences: only Newton's rate rests on them."""
        g, c = np.zeros((self.count, self.count)), np.zeros((self.count, self.count))
        for k in range(self.count):
            step = 1e-6 if k < len(self.description.nodes) else 1e-9
            up, down = x.copy(), x.copy()
            up[k] += step
            down[k] -= step
            (f1, q1), (f0, q0) = self(up, time), self(down, time)
            g[:, k], c[:, k] = (f1 - f0) / (2 * step), (q1 - q0) / (2 * step)
        return g, c

    def close(self):
        self.process.stdin.close()
        self.process.wait()


def rest(planes):
    """The operating point: Newton on `f` from zero, half the supply on every node at most a step."""
    x = np.zeros(planes.count)
    for _ in range(200):
        f, _ = planes(x, 0.0)
        g, _ = planes.jacobians(x, 0.0)
        move = np.linalg.solve(g, -f)
        x = x + move * min(1.0, 0.3 / max(1e-30, np.abs(move[:len(planes.description.nodes)]).max()))
        if np.abs(move).max() < 1e-14:
            return x
    raise SystemExit("no operating point")


def collocation(description, step, work):
    """The watched nodes at every step end: rows of the time, then the nodes.
    Steps of at most `step`, whole between two corners."""
    planes = Planes(description, work)
    n = planes.count
    x = rest(planes)
    watched = [planes.names.index(node) for node in description.watch]
    rows = [[0.0] + [x[k] for k in watched]]
    edges = corners(description)
    for first, last in zip(edges, edges[1:]):
        steps = int(np.ceil((last - first) / step - 1e-9))
        h = (last - first) / steps
        for k in range(steps):
            time = first + k * h
            _, before = planes(x, time)
            g, c = planes.jacobians(x, time + h / 2)
            matrix = np.linalg.inv(np.kron(np.eye(3), c / h) + np.kron(WEIGHTS, g))
            stages, last_move = np.tile(x, (3, 1)), np.inf
            for _ in range(NEWTON_MAX):
                # A stage at a corner takes the source's value from inside this step: a pulse is continuous.
                values = [planes(stage, time + node * h) for stage, node in zip(stages, NODES)]
                f = np.array([value[0] for value in values])
                q = np.array([value[1] for value in values])
                move = -(matrix @ ((q - before) / h + WEIGHTS @ f).ravel()).reshape(3, n)
                stages += move
                size = np.abs(move[:, :len(description.nodes)]).max()
                if size < 1e-13 or (size < 1e-10 and size >= last_move):
                    break
                last_move = size
            else:
                raise SystemExit(f"collocation stalls at {time} by {size}")
            x = stages[2]
            rows.append([time + h] + [x[k] for k in watched])
    planes.close()
    return np.array(rows)


def main():
    sys.dont_write_bytecode = True
    import compare
    with tempfile.TemporaryDirectory() as work:
        for name in ("rc", "rlc", "ladder_20", "one_transistor"):
            description = compare.CASES[name]()
            coarse, fine = (collocation(description, step, work) for step in (2e-12, 1e-12))
            line = f"{name}: collocation at 2 and 1 ps differ by {np.abs(coarse[:, 1:] - fine[::2, 1:]).max():.1e} V"
            if not description.transistors:
                line += f"; from the closed form by {np.abs(linear(description, fine[:, 0]) - fine[:, 1:]).max():.1e} V"
            print(line, flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
