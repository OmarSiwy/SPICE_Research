#!/usr/bin/env python3
"""The extracted sky130 blocks of round 4 as the campaign's inputs.

    python3 -I designs.py <name> ...     writes $MATRIX_DATA/designs/<name>.design, .pattern and cases/<name>.txt

`.design` is the element list (matrix.hpp reads it). `cases/<name>.txt` is a deck for the testbed: the block's real wires,
coupling, supply mesh and cells, with the testbed's BSIM4 cards in place of sky130's (same widths, 0.1 um long), its
supply at 1.2 V, and a pulse of its own on every input port. The pickles are untrusted: the testbed's unpickler builds
arrays and nothing else.
"""
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
TESTBED = os.path.join(HERE, "..", "..", "testbed")
sys.dont_write_bytecode = True
sys.path[:0] = [TESTBED, os.path.join(TESTBED, "..", "vs-ngspice")]
import compare  # noqa: E402
import layouts  # noqa: E402

DATA = os.environ.get("MATRIX_DATA", "/home/claude/work/testbed-data-matrix")
GROUND, SUPPLY, SIGNAL = -1, -2, -3    # round 4's lib.py


def pulses(count, seed=1):
    """One pulse a port: 0.4 to 1.2 ns long, 50 ps edges. Every corner falls on a grid of 50 ps, as a clocked chip's
    inputs do: each corner cuts a step, and 600 ports with corners anywhere would leave none longer than 0.4 ps. A delay
    is at most 0.3 of the period, so that a run of the same pulses that ends at the deck's zero ends low."""
    random = np.random.default_rng(seed)
    periods = random.choice([8, 12, 16, 20, 24], count)     # in 50 ps
    delays = np.floor(random.random(count) * (0.3 * periods + 1)).astype(int)
    grid = lambda k: float(f"{50 * int(k)}e-12")
    return [(0.0, compare.SUPPLY, grid(d), 50e-12, 50e-12, grid(p // 2 - 1), grid(p)) for d, p in zip(delays, periods)]


def write(name):
    with open(os.path.join(layouts.DESIGNS, f"ckt_{name}.pkl"), "rb") as file:
        d = layouts.Arrays(file).load()
    n = d["types"].size
    ri, rj, ohms = (np.asarray(a) for a in d["r"])
    ci, cj, farads, coupling = (np.asarray(a) for a in d["c"])
    drain, gate, source, bulk, width, p_channel = (np.asarray(a) for a in d["m"])
    with open(os.path.join(DATA, "designs", name + ".design"), "wb") as out:
        np.array([n, ri.size, ci.size, drain.size], np.int64).tofile(out)
        for a, kind in ((d["types"], np.int32), (ri, np.int32), (rj, np.int32), (ohms, np.float64), (ci, np.int32), (cj, np.int32), (farads, np.float64), (coupling, np.int32),
                        (drain, np.int32), (gate, np.int32), (source, np.int32), (bulk, np.int32), (width, np.float64), (p_channel, np.int32)):
            np.asarray(a).astype(kind).tofile(out)

    ports = [k for k in range(ri.size) if SIGNAL in (ri[k], rj[k])]
    port_of = {k: j for j, k in enumerate(ports)}
    label = lambda i, k=None: {GROUND: "0", SUPPLY: "vdd"}.get(int(i)) or (f"in{port_of[k]}" if i == SIGNAL else f"n{i}")
    lines = ["node vdd"] + [f"node in{j}" for j in range(len(ports))] + [f"node n{i}" for i in range(n)]
    sizes = np.round(np.asarray(width, float) * 0.65, 3)
    for channel, name_of in ((False, "nch"), (True, "pch")):
        parameters = " ".join(f"{k}={v!r}" for k, v in compare.card(name_of)[1])
        for w in np.unique(sizes[p_channel.astype(bool) == channel]):
            geometry = f"w={w * 1e-6!r} l=1e-07 ad={w * 0.25e-12!r} as={w * 0.25e-12!r} pd={2 * w * 1e-6 + 5e-7!r} ps={2 * w * 1e-6 + 5e-7!r}"
            lines.append(f"card {name_of}_{w} bsim4va {np.sum((sizes == w) & (p_channel.astype(bool) == channel))} geometry {geometry} parameters {parameters}".replace("np.float64(", "").replace(")", ""))
    lines.append(f"vdc vdd 0 {compare.SUPPLY!r}")
    lines += [f"vpulse in{j} 0 " + " ".join(repr(v) for v in p) for j, p in enumerate(pulses(len(ports)))]
    lines += [f"r {label(a, k)} {label(b, k)} {float(v)!r}" for k, (a, b, v) in enumerate(zip(ri, rj, ohms))]
    lines += [f"c {label(a)} {label(b)} {float(v)!r}" for a, b, v in zip(ci, cj, farads)]
    lines += [f"m {'pch' if p else 'nch'}_{w} n{a} n{g} n{s} n{b}" for a, g, s, b, w, p in zip(drain, gate, source, bulk, sizes, p_channel)]
    lines.append("tran 1e-11 1e-09")
    with open(os.path.join(DATA, "cases", name + ".txt"), "w") as out:
        out.write("\n".join(lines) + "\n")
    print(f"{name}: {n} nodes, {ri.size} R, {ci.size} C ({int(coupling.sum())} coupling), {drain.size} transistors, {len(ports)} ports", flush=True)


if __name__ == "__main__":
    for folder in ("designs", "cases", "matrices", "build"):
        os.makedirs(os.path.join(DATA, folder), exist_ok=True)
    for design in sys.argv[1:]:
        write(design)
