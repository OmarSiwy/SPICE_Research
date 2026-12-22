#!/usr/bin/env python3
"""The testbed's runner with this batch's own cases beside the shared ones.

    TESTBED_DATA=<own folder> python3 own.py make            decks, ngspice's answers, fine references
    TESTBED_DATA=<own folder> python3 own.py bound <args>    testbed/bound.py
    TESTBED_DATA=<own folder> python3 own.py <args>          testbed/run.py, any arguments

Groups added: `free` (no transistor at all), `gain` (amplifiers, where a small node error is a large one elsewhere) and
`clocked` (ten periods of one stimulus). TESTBED_DATA holds links to the shared data and its own build folder, so that
batches do not build into each other.
"""
import json
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import cases  # noqa: E402
import compare  # noqa: E402  (cases.py puts its folder on the path)

GROUPS = {
    "free": (["line_200", "net_400"], ["line_2k", "net_2k"]),
    "gain": (["opamp_loop", "opamp_open", "chain_analog"], ["opamp_loop", "opamp_open", "chain_analog"]),
    "clocked": (["logic_clocked"], ["logic_clocked"]),
}
RECORD = os.path.join(HERE, "cases.json")


def line(segments):
    """A driver of 100 ohm and an RC line: a package or a long wire with nothing nonlinear on it."""
    d = compare.Description()
    d.vpulse("vin", "in", "0", *compare.PULSE)
    d.r("in", "n0", 100.0)
    for k in range(segments):
        d.r(f"n{k}", f"n{k + 1}", 20.0)
        d.c(f"n{k + 1}", "0", 0.5e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def net(side):
    """A supply mesh of side x side points, 0.5 ohm and 20 fF each, a DC feed at one corner and a pulsed load through
    50 ohm at the other: an extracted grid without its transistors."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vload", "load", "0", *compare.PULSE)
    d.r("vdd", "p0_0", 0.1)
    for r in range(side):
        for c in range(side):
            d.c(f"p{r}_{c}", "0", 20e-15)
            if c:
                d.r(f"p{r}_{c - 1}", f"p{r}_{c}", 0.5)
            if r:
                d.r(f"p{r - 1}_{c}", f"p{r}_{c}", 0.5)
    d.r("load", f"p{side - 1}_{side - 1}", 50.0)
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def opamp(closed):
    """Five-transistor stage, common-source second stage, Miller capacitor: a gain of several hundred. Closed: a
    follower that takes a 100 mV step. Open: a 2 mV square wave between its inputs, so that the output swings on it."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vdc("vbias", "bias", "0", 0.45)
    if closed:
        d.vpulse("vin", "plus", "0", 0.6, 0.7, 0.2e-9, 20e-12, 20e-12, 1.8e-9, 4e-9)
    else:
        d.vpulse("vin", "plus", "0", 0.599, 0.601, 0.2e-9, 20e-12, 20e-12, 1.8e-9, 4e-9)
    minus = "out"
    if not closed:
        d.vdc("vref", "minus", "0", 0.6)
        minus = "minus"
    d.m("nch", 3.2, "tail", "bias", "0", "0")
    d.m("nch", 3.2, "mirror", minus, "tail", "0")
    d.m("nch", 3.2, "first", "plus", "tail", "0")
    d.m("pch", 1.6, "mirror", "mirror", "vdd", "vdd")
    d.m("pch", 1.6, "first", "mirror", "vdd", "vdd")
    d.m("pch", 6.4, "out", "first", "vdd", "vdd")
    d.m("nch", 6.4, "out", "bias", "0", "0")
    d.c("out", "zero", 20e-15)
    d.r("zero", "first", 1e3)
    d.c("out", "0", 50e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9))


def analog_chain():
    """Fifty inverting amplifiers of gain near one in a row, all biased where both transistors conduct."""
    d = compare.inverting_chain(50)
    d.sources = [(n, p, m, ("pulse", (0.53, 0.57, 0.1e-9, 20e-12, 20e-12, 0.9e-9, 2e-9)) if n == "vin" else kind, ac if n != "vin" else None)
                 for n, p, m, kind, ac in d.sources]
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def clocked():
    """`logic_100` with its eight clocks at one period of 400 ps, each at its own phase: ten periods."""
    d = compare.logic(5, 6)
    period = 400e-12
    d.sources = [(n, p, m, ("pulse", (0.0, compare.SUPPLY, (20 + 40 * int(n[2:])) * 1e-12, 20e-12, 20e-12, period / 2 - 20e-12, period)) if n.startswith("vp") else kind, ac)
                 for n, p, m, kind, ac in d.sources]
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9))


OWN = {"line_200": lambda: line(200), "line_2k": lambda: line(2000), "net_400": lambda: net(20), "net_2k": lambda: net(45),
       "opamp_loop": lambda: opamp(True), "opamp_open": lambda: opamp(False), "chain_analog": analog_chain, "logic_clocked": clocked}

shared = cases.describe
cases.describe = lambda name: OWN[name]() if name in OWN else shared(name)


def make():
    record = json.load(open(RECORD)) if os.path.exists(RECORD) else {}
    cases.RECORD = RECORD
    for sizes in GROUPS.values():
        for name in dict.fromkeys(n for size in sizes for n in size):
            cases.make(name, False, record)


if __name__ == "__main__":
    if sys.argv[1:2] == ["make"]:
        make()
        sys.exit()
    cases.GROUPS.update(GROUPS)
    cases.TRANSIENT = cases.TRANSIENT + tuple(GROUPS)
    if sys.argv[1:2] == ["bound"]:
        import bound
        del sys.argv[1]
        sys.exit(bound.main())
    import run
    if "--baseline" in sys.argv:            # the runner reads one record: ours with the shared one behind it
        merged = json.load(open(cases.RECORD)) | json.load(open(RECORD))
        path = os.path.join(cases.DATA, "cases.json")
        json.dump(merged, open(path, "w"))
        cases.RECORD = path
    sys.exit(run.main())
