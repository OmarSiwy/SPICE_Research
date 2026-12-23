#!/usr/bin/env python3
"""A circuit of letter c's own, made after the three ideas and before their lines were run, unlike the testbed's: two supplies
(1.1 V on a resistive mesh, 0.85 V straight), so tolerances and overdrive differ; a ring that clocks everything through wires, so
nothing repeats with an input; ripple counters of transmission-gate flip-flops; logic behind them that rests most of
the time; a bus whose lines couple into dynamic nodes, which float and leak, and into an open-loop amplifier.

    python3 c_chip.py            writes $TESTBED_DATA/cases/c_chip.txt and .ngspice (stock ngspice 45.2, every node)
"""
import os
import random
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "testbed"))
import cases  # noqa: E402
import compare  # noqa: E402


def chip(seed=77, side=7, counters=6, bits=6, gates=260):
    pick = random.Random(seed)
    d = compare.Description()
    d.vdc("vtop", "top", "0", 1.1)
    d.vdc("vlow", "low", "0", 0.85)
    d.vdc("vref", "ref", "0", 0.7)
    d.vpulse("ven", "en", "0", 0.0, 1.1, 0.15e-9, 30e-12, 30e-12, 40e-9, 80e-9)
    # The mesh: 3 ohm a side, 20 fF a crossing, fed at two corners.
    p = lambda i, j: f"p{i}_{j}"
    for i in range(side):
        for j in range(side):
            d.c(p(i, j), "0", 20e-15)
            if i: d.r(p(i - 1, j), p(i, j), 3.0)
            if j: d.r(p(i, j - 1), p(i, j), 3.0)
    d.r("top", p(0, 0), 1.0)
    d.r("top", p(side - 1, side - 1), 1.0)
    somewhere = lambda: p(pick.randrange(side), pick.randrange(side))

    def inverter(a, out, up, size=1):
        d.m("pch", .8 * size, out, a, up, up)
        d.m("nch", .4 * size, out, a, "0", "0")

    def nand(a, b, out, up):
        d.m("pch", .8, out, a, up, up)
        d.m("pch", .8, out, b, up, up)
        d.m("nch", .8, out, a, out + "_x", "0")
        d.m("nch", .8, out + "_x", b, "0", "0")

    def nor(a, b, out, up):
        d.m("pch", 1.6, out + "_x", a, up, up)
        d.m("pch", 1.6, out, b, out + "_x", up)
        d.m("nch", .4, out, a, "0", "0")
        d.m("nch", .4, out, b, "0", "0")

    def wire(a, b, segments=3, ohms=150.0, farads=0.8e-15):
        for k in range(segments):
            end = b if k == segments - 1 else f"{b}_w{k}"
            d.r(a, end, ohms)
            d.c(end, "0", farads)
            a = end

    # Two rings: one on the mesh, the clock; one of five stages at 0.85 V that nobody listens to but the bus.
    up = somewhere()
    nand("en", "k4", "k0", up)
    for k in range(1, 5):
        inverter(f"k{k - 1}", f"k{k}", up)
        d.c(f"k{k}", "0", 0.5e-15)
    nand("en", "s4", "s0", "low")
    for k in range(1, 5):
        inverter(f"s{k - 1}", f"s{k}", "low")
    inverter("k4", "ckb0", somewhere(), 2)
    inverter("ckb0", "ck0", somewhere(), 4)

    # Ripple counters. A flip-flop: two latches of a transmission gate, two inverters and a weak gate back.
    outs = []

    def flipflop(name, clock, up):
        ck, ckb, q, qb = clock, name + "cb", name + "q", name + "qb"
        inverter(ck, ckb, up)
        for stage, (a, on, off) in enumerate(((qb, ckb, ck), (name + "m2", ck, ckb))):
            x, y, z = (f"{name}{c}{stage}" for c in "xyz")
            y, z = (name + "m1", name + "m2") if stage == 0 else (qb, q)
            d.m("nch", .8, a, on, x, "0"); d.m("pch", .8, a, off, x, up)
            inverter(x, y, up); inverter(y, z, up)
            d.m("nch", .4, z, off, x, "0"); d.m("pch", .4, z, on, x, up)
        low = pick.random() < .5
        d.nodesets.extend([(name + "x0", 1.1 * (not low)), (name + "m1", 1.1 * low), (name + "m2", 1.1 * (not low)), (name + "x1", 1.1 * low), (qb, 1.1 * (not low)), (q, 1.1 * low)])
        return q, qb

    for c in range(counters):
        clock = f"c{c}ck"
        wire("ck0", clock, pick.randrange(2, 6))
        for b in range(bits):
            q, qb = flipflop(f"c{c}b{b}_", clock, somewhere())
            outs += [q, qb]
            clock = qb
    # Logic behind the counters, some of it at rest for good since the high bits do not move in the run.
    pool = list(outs)
    for g in range(gates):
        a, b = pick.sample(pool[-160:], 2)
        (nand if pick.random() < .6 else nor)(a, b, f"g{g}", somewhere())
        pool.append(f"g{g}")
        if pick.random() < .3:
            wire(f"g{g}", f"g{g}far", 2)
            pool.append(f"g{g}far")
    # The bus: eight lines of six segments beside each other, driven by clock, low ring and logic; every other line is a dynamic node.
    for line in range(8):
        for k in range(6):
            d.r(f"b{line}_{k}", f"b{line}_{k + 1}", 120.0)
            d.c(f"b{line}_{k + 1}", "0", 1e-15)
            if line: d.c(f"b{line - 1}_{k + 1}", f"b{line}_{k + 1}", 2e-15)
        if line % 2 == 0: inverter(("k3", "s4", outs[0], "g5")[line // 2], f"b{line}_0", somewhere(), 3)
        else:
            d.m("pch", .4, f"b{line}_0", "en", somewhere(), "top")          # charged until the start, then left alone
            inverter(f"b{line}_6", f"d{line}", somewhere())
    # An open-loop amplifier that hears the bus through 0.3 fF.
    d.r("top", "bias", 20e3); d.m("nch", .8, "bias", "bias", "0", "0")
    d.m("nch", 1.6, "tail", "bias", "0", "0")
    d.m("nch", 3.2, "am", "ref", "tail", "0"); d.m("nch", 3.2, "ao", "ain", "tail", "0")
    d.m("pch", 1.6, "am", "am", "top", "top"); d.m("pch", 1.6, "ao", "am", "top", "top")
    d.r("ref", "ain", 200e3); d.c("ain", "b1_6", .3e-15); d.c("ao", "0", 5e-15)
    d.m("pch", 1.6, "a2", "ao", "top", "top"); d.m("nch", 1.6, "a2", "bias", "0", "0"); d.c("a2", "0", 3e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 12e-9))


if __name__ == "__main__":
    d = chip()
    d.watch = list(d.nodes)
    base = os.path.join(cases.DATA, "cases", "c_chip")
    open(base + ".txt", "w").write(d.core_text())
    print(d.size())
    with tempfile.TemporaryDirectory() as work:
        out = os.path.join(work, "out")
        deck, files = cases.in_parts(d.ngspice_deck(out), out, d.nodes)
        run = compare.run_ngspice(compare.NGSPICE, deck, work, "deck")
        rows = cases.read_parts(files)
    cases.write_table(base + ".ngspice", rows)
    print({k: run["rusage"][k] for k in ("Accepted timepoints", "Rejected timepoints", "Transient iterations")})
