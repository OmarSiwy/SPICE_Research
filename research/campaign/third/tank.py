#!/usr/bin/env python3
"""Question 1: what third order feeds into an oscillation (REPORT.md, "On ngspice's own steps").

    python3 tank.py                               a coil and a capacitor with a transistor's current, by numbers alone
    TESTBED_DATA=<folder> python3 tank.py make    `t_tank`: deck, ngspice's answers, fine reference; then rings.py reads it

A resonance of one radian a second. The coil and its loss keep the trapezoid; `w` weighs the transistor's current at the last three points.
"""
import math
import os
import sys

import numpy as np

TRAPEZOID, THIRD = (.5, .5, 0), (5 / 12, 8 / 12, -1 / 12)


def growth(steps, w, of_volts, of_coil, loss=0., coil=True):
    """The swing after one period over that before it: C = L = 1, a transistor's current `of_volts` v + `of_coil` i into the net; without
    a coil the second state is a net too, driven by a transistor (a gyrator), and its current is weighed by `w` as well."""
    h, u = 2 * math.pi / steps, TRAPEZOID if coil else w
    # v' = -i - loss v + of_volts v + of_coil i,  i' = v; unknown (v, i) at the new point, known at the two before.
    def side(k):
        return h * np.array([[w[k] * of_volts - TRAPEZOID[k] * loss, w[k] * of_coil - u[k]], [u[k], 0]])
    new = np.eye(2) - side(0)
    one, two = np.linalg.solve(new, np.eye(2) + side(1)), np.linalg.solve(new, side(2))
    return max(abs(np.linalg.eigvals(np.block([[one, two], [np.eye(2), np.zeros((2, 2))]])))) ** steps


def limited(steps, w, quality, periods):
    """Swing and period of a coil's oscillator with loss 1/quality and a pair of transistors that gives 2/quality and limits (tanh)."""
    h, v, i, gain = 2 * math.pi / steps, .1, 0., 2 / quality
    flow = lambda x: gain * math.tanh(x)
    before, now, rows = flow(v), flow(v), []
    for k in range(int(periods * steps)):
        x = v
        for _ in range(50):                                 # Newton on the new voltage; the coil's current follows from it
            j = i + h / 2 * (x + v)
            f = x - v + h * ((j + i) / 2 + (x + v) / 2 / quality) - h * (w[0] * flow(x) + w[1] * now + w[2] * before)
            d = 1 + h * (h / 4 + .5 / quality) - h * w[0] * gain / math.cosh(x) ** 2
            x -= f / d
            if abs(f) < 1e-14:
                break
        i += h / 2 * (x + v)
        v, before, now = x, now, flow(x)
        rows.append((v, i))
    late = np.array(rows[-int(20 * steps):])
    angle = np.unwrap(np.arctan2(late[:, 0], late[:, 1]))
    return float(np.hypot(late[:, 0], late[:, 1]).mean()), float(2 * math.pi * h * (len(late) - 1) / abs(angle[-1] - angle[0]))


def resonator(new, ohms=6400.):
    """Two pairs of nets that drive each other round. On each net an inverter back on itself holds the pair's middle, and one from its
    partner gives back what the three take; the resistor sets what is left of the loss. A step through 2 fF sets it ringing."""
    d = new.compare.Description()
    d.vdc("vdd", "vdd", "0", 1.8)
    d.vpulse("vkick", "kick", "0", 0.0, 0.5, 0.2e-9, 50e-12, 50e-12, 90e-9, 200e-9)
    for gate, out in (("x", "yn"), ("xn", "y"), ("y", "x"), ("yn", "xn")):
        d.inverter(gate, out)
    for n, partner in (("x", "xn"), ("xn", "x"), ("y", "yn"), ("yn", "y")):
        d.inverter(n, n + "o"); d.r(n + "o", n, ohms); d.inverter(partner, n)
        d.c(n, "0", 16e-15)
    d.c("kick", "x", 2e-15)
    return new.tran(d, ("tran", 10e-12, 12e-9))


def main():
    print("growth of a lossless swing in one period: steps, the trapezoid, third order")
    for steps in (20, 40, 80):
        for what, given in (("transistors alone, a gyrator", (0, 0, 0, False)), ("a coil, no transistor current", (0, 0)),
                            ("a coil, a pair gives what the loss 0.1 takes", (.1, 0, .1)), ("a coil, a tenth of its current through a transistor", (0, -.1))):
            print(f"  {steps:3d}  {what:52s} {growth(steps, TRAPEZOID, *given):.7f}  {growth(steps, THIRD, *given):.7f}")
    print("the same at 56 steps, transistors alone, a wire takes so much of the admittance and transistors give it back")
    for wire in (0, .1, .2, .4, .8):
        print(f"  {wire:.1f}  {growth(56, TRAPEZOID, wire, 0, wire, False):.7f}  {growth(56, THIRD, wire, 0, wire, False):.7f}")
    print("a coil's oscillator that limits: steps, quality, swing and period, the trapezoid and third order; the last line of each is 1280 steps")
    for quality in (10, 100, 1000):
        for steps in (20, 40, 80, 1280):
            if steps == 1280 and quality > 100:
                continue
            a, b = (limited(steps, w, quality, 20 + 12 * quality) for w in (TRAPEZOID, THIRD))
            print(f"  {quality:5d} {steps:5d}   swing {a[0]:.6f} {b[0]:.6f}   period over 2 pi {a[1] / 2 / math.pi:.6f} {b[1] / 2 / math.pi:.6f}")


if __name__ == "__main__":
    sys.dont_write_bytecode = True
    if sys.argv[1:] == ["make"]:
        import new
        shared = new.cases.describe
        new.cases.describe = lambda name: resonator(new) if name == "t_tank" else shared(name)
        new.cases.RECORD = os.path.join(new.cases.DATA, "t_tank.json")
        new.cases.make("t_tank", False, {})
    else:
        main()
