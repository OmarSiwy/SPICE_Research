#!/usr/bin/env python3
"""The testbed's runner with this batch's own cases beside the shared ones.

    TESTBED_DATA=<own folder> python3 own.py make            decks, ngspice's answers, fine references
    TESTBED_DATA=<own folder> python3 own.py bound <args>    testbed/bound.py
    TESTBED_DATA=<own folder> python3 own.py <args>          testbed/run.py, any arguments

Groups added: `free` (no transistor at all), `gain` (amplifiers, where a small node error is a large one elsewhere),
`break` (built to break a rule), `clocked` (ten periods of one stimulus) and `big` (10,000 transistors, where the 50x
target is set). TESTBED_DATA holds links to the shared data and its own build folder, so that batches do not build into
each other.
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
    "big": (["logic_10k", "sram_10k"], ["logic_10k", "sram_10k", "ring_10k", "tran_chain_10k", "tran_post_2k"]),
    "break": (["latch_trip", "quiet_200", "floating", "edge_1ps", "edge_1fs", "mesh_stiff"],) * 2,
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
    """Five-transistor stage, common-source second stage. Closed: compensated, a follower that takes a 200 mV step and
    back. Open: no compensation, 60 mV of drive between its inputs and back, so that the output crosses its whole range
    with a gain of over a thousand from input to output."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vdc("vbias", "bias", "0", 0.55)
    minus = "out"
    if closed:
        d.vpulse("vin", "plus", "0", 0.55, 0.75, 0.2e-9, 20e-12, 20e-12, 1.8e-9, 4e-9)
    else:
        d.vpulse("vin", "plus", "0", 0.57, 0.63, 2e-9, 0.2e-9, 0.2e-9, 18e-9, 40e-9)
        d.vdc("vref", "minus", "0", 0.6)
        minus = "minus"
    d.m("nch", 3.2, "tail", "bias", "0", "0")
    d.m("nch", 3.2, "mirror", minus, "tail", "0")
    d.m("nch", 3.2, "first", "plus", "tail", "0")
    d.m("pch", 1.6, "mirror", "mirror", "vdd", "vdd")
    d.m("pch", 1.6, "first", "mirror", "vdd", "vdd")
    d.m("pch", 6.4, "out", "first", "vdd", "vdd")
    d.m("nch", 6.4 if closed else 4, "out", "bias", "0", "0")
    if closed:
        d.c("out", "zero", 10e-15)
        d.r("zero", "first", 1e3)
    d.c("out", "0", 5e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9) if closed else ("tran", 100e-12, 40e-9))


def analog_chain():
    """Eight inverters in a row, the input moving 12 mV across their common threshold: a gain of 23 a stage at DC, so
    that the last stages swing from rail to rail on what the first makes of a few millivolts."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.56, 0.572, 1e-9, 0.2e-9, 0.2e-9, 19e-9, 40e-9)
    previous = "in"
    for k in range(8):
        d.inverter(previous, f"o{k}")
        previous = f"o{k}"
    return compare.with_analysis(d, ("tran", 100e-12, 40e-9))


def latch_trip(width=None):
    """A memory cell written through one small transistor by a word line pulse that is only just long enough: the cell
    hangs near its trip point before it falls."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vw", "word", "0", 0.0, compare.SUPPLY, 0.1e-9, 10e-12, 10e-12, width or TRIP, 10e-9)
    d.vdc("vb", "bit", "0", 0.0)
    d.inverter("q", "qb")
    d.inverter("qb", "q")
    d.m("nch", 1.6, "bit", "word", "q", "0")
    d.c("q", "0", 2e-15)
    d.c("qb", "0", 2e-15)
    d.nodesets += [("q", compare.SUPPLY), ("qb", 0.0)]
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def quiet_node():
    """A bit line with 200 shut transistors on it and one that opens."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vp", "pre", "0", 0.0, compare.SUPPLY, 0.2e-9, 20e-12, 20e-12, 1.5e-9, 10e-9)
    d.vpulse("vr", "read", "0", 0.0, compare.SUPPLY, 0.4e-9, 20e-12, 20e-12, 1e-9, 10e-9)
    d.m("pch", 3.2, "line", "pre", "vdd", "vdd")
    d.m("nch", 0.8, "line", "read", "0", "0")
    for k in range(200):
        d.m("nch", 0.4, "line", "0", "0", "0")
    d.inverter("line", "sense")
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def floating():
    """Two gates that only capacitors reach."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", *compare.PULSE)
    d.c("in", "f1", 5e-15)
    d.c("f1", "0", 2e-15)
    d.inverter("f1", "o1")
    d.c("o1", "f2", 5e-15)
    d.inverter("f2", "o2")
    d.c("o2", "0", 5e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def edges(rise):
    """`logic_100` with clock edges of `rise` seconds."""
    d = compare.logic(5, 6)
    d.sources = [(n, p, m, ("pulse", v[1][:3] + (rise, rise) + v[1][5:]) if v[0] == "pulse" else v, ac) for n, p, m, v, ac in d.sources]
    return compare.with_analysis(d, ("tran", 10e-12, 1e-9))


def stiff_mesh():
    """`mesh_100` on 5 milliohm segments with 2 pF at every fourth point: time constants from femtoseconds to nanoseconds."""
    d = cases.pulsed_mesh(8, 8)
    d.resistors = [(a, b, ohms / 100 if ohms == 0.5 else ohms) for a, b, ohms in d.resistors]
    d.capacitors = [(a, b, 2e-12 if farads == 20e-15 and k % 4 == 0 else farads) for k, (a, b, farads) in enumerate(d.capacitors)]
    return d


TRIP = 75e-12        # trip.py: ngspice writes the cell from 72.3 ps at its defaults, from 73.1 in its fine run


def clocked():
    """`logic_100` with its eight clocks at one period of 400 ps, each at its own phase: ten periods."""
    d = compare.logic(5, 6)
    period = 400e-12
    d.sources = [(n, p, m, ("pulse", (0.0, compare.SUPPLY, (20 + 40 * int(n[2:])) * 1e-12, 20e-12, 20e-12, period / 2 - 20e-12, period)) if n.startswith("vp") else kind, ac)
                 for n, p, m, kind, ac in d.sources]
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9))


OWN = {"line_200": lambda: line(200), "line_2k": lambda: line(2000), "net_400": lambda: net(20), "net_2k": lambda: net(45),
       "opamp_loop": lambda: opamp(True), "opamp_open": lambda: opamp(False), "chain_analog": analog_chain, "logic_clocked": clocked,
       "latch_trip": latch_trip, "quiet_200": quiet_node, "floating": floating, "edge_1ps": lambda: edges(1e-12),
       "edge_1fs": lambda: edges(1e-15), "mesh_stiff": stiff_mesh}

def baseline_path(kind, case, options):
    """Where the result of a run without ideas is kept: under a hash of the engine, the prices, the case and its tolerances."""
    import glob
    import hashlib
    import testbed
    folder = os.path.join(cases.DATA, "baselines")
    os.makedirs(folder, exist_ok=True)
    text = hashlib.sha256()
    for path in sorted(glob.glob(os.path.join(testbed.HERE, "engine", "*")) + [os.path.join(testbed.HERE, f) for f in ("prices.json", "price.py", "ideas/ci-grid.cpp")]):
        text.update(open(path, "rb").read())
    circuit = cases.digest(os.path.join(cases.DATA, "cases", case + ".txt"))
    known = {k: str(float(v)) for k, v in options.items() if k in ("scale", "rel", "volt", "current", "charge", "truncation", "longest_step_scale")}
    name = hashlib.sha256(repr((text.hexdigest(), kind, case, circuit, sorted(known.items()))).encode()).hexdigest()[:24]
    return os.path.join(folder, name + ".json")


def keep_baselines():
    """A run without ideas happens once; run.py and sweep.py then read it."""
    import testbed
    fresh = testbed.run

    def run(bench, case, ideas=(), prices=None, keep_rounds=False, **options):
        if ideas or keep_rounds or prices is None or bench == "matrix" or {"waveform", "matrices"} & set(options):
            return fresh(bench, case, ideas, prices, keep_rounds, **options)
        path = baseline_path(bench, case, options)
        if os.path.exists(path):
            return json.load(open(path))
        result = fresh(bench, case, ideas, prices, keep_rounds, **options)
        with open(path + str(os.getpid()), "w") as file:
            json.dump(result, file)
        os.replace(path + str(os.getpid()), path)
        return result
    testbed.run = run


shared = cases.describe
cases.describe = lambda name: OWN[name]() if name in OWN else shared(name)


def need(names):
    """Makes those of this batch's cases that a run names and the data folder lacks."""
    record = json.load(open(RECORD))
    kept, cases.RECORD = cases.RECORD, os.path.join(cases.DATA, "own-cases.json")
    for name in names:
        base = os.path.join(cases.DATA, "cases", name)
        if (name in OWN or name in GROUPS["big"][1]) and not os.path.exists(base + ".fine"):
            record.pop(name, None)
            cases.make(name, False, record)
    cases.RECORD = kept


def make():
    record = json.load(open(RECORD)) if os.path.exists(RECORD) else {}
    cases.RECORD = RECORD
    for sizes in GROUPS.values():
        for name in dict.fromkeys(n for size in sizes for n in size if not os.path.exists(os.path.join(cases.DATA, "cases", n + ".fine"))):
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
    keep_baselines()
    sys.exit(run.main())
