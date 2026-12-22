#!/usr/bin/env python3
"""Backward pipelining (r3-wavepipe): can an extra point close behind the last one lengthen the next step?

    python3 -I pipelining.py

WavePipe's backward threads compute points close to the newest one, so that a multistep formula sees a short last step and
allows a longer next one. The local error of a step h after a step g is k(g/h) h^3 x'''. For Gear's second-order formula
    k = (1 + r)^2 / (6 r (1 + 2 r)) with r = h/g,
which the program checks by stepping x = t^3 exactly; the trapezoid is a one-step formula and k = 1/12 whatever g is.
"""
def gear_error(h, g):
    # BDF2 on x' = 3 t^2 from exact points -g, 0 to h, x = t^3.
    r = h / g
    a0, a1, a2 = (1 + 2 * r) / (1 + r), -(1 + r), r * r / (1 + r)
    x = (h * 3 * h * h - a1 * 0 - a2 * (-g) ** 3) / a0
    return abs(x - h ** 3) / (6 * h ** 3)               # x''' = 6


for r in (1, 2, 4, 10, 100, 1e6):
    k = (1 + r) ** 2 / (6 * r * (1 + 2 * r))
    print(f"next step {r:9g} times the last: Gear {gear_error(1.0, 1 / r):.5f} (formula {k:.5f}), trapezoid {1 / 12:.5f}; Gear's longest step against the trapezoid's {(1 / 12 / k) ** (1 / 3):.3f}")
