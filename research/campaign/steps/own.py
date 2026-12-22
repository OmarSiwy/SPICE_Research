#!/usr/bin/env python3
"""The testbed's runner with this batch's own cases beside the shared ones.

    TESTBED_DATA=<own folder> python3 own.py make [case ...]  decks, ngspice's answers, fine references
    TESTBED_DATA=<own folder> python3 own.py bound <args>     testbed/bound.py
    TESTBED_DATA=<own folder> python3 own.py <args>           testbed/run.py, any arguments

TESTBED_DATA holds links to the shared data and a build folder of its own, so that batches do not build into each other.
Groups added:
  big     10,000 transistors and extracted wires, where the 50x target is set
  free    no transistor at all: a line, and a supply grid with many slow loads
  stiff   request 38's circuit (0.5 ohm, 20 fF, 10 fs a mesh point) at the sizes it was reported to fail, and a mesh a
          hundred times stiffer
  digital transistor circuits around behavioural flip-flops, which r3-S2.cpp drives
  short   pulses of 3 to 80 ps with edges of 0.2 and 2 ps
  orbit   free rings of 5 and 11 stages, bare and with 5 fF a stage
  period  driven circuits with a period: an amplifier (the iterations batch's circuit) and random logic on one clock
  edges_* the busy circuits with every fast edge (20 ps) made 1, 10 or 50 ps, the pulse's middle where it was
  skew    pins that ramp one after another, each start 3 ps or less behind the one before (r3-S3's circuit)
"""
import json
import os
import sys

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "testbed"))
import cases  # noqa: E402
import compare  # noqa: E402  (cases.py puts its folder on the path)
import own_snaps  # noqa: E402

GROUPS = {
    "big": (["logic_10k"], ["logic_10k", "sram_10k", "tran_chain_10k", "tran_post_2k"]),
    "free": (["line_200", "grid_400"], ["line_2k", "grid_2k"]),
    "stiff": (["mesh_16", "mesh_16_stiff"], ["mesh_16", "mesh_16_stiff", "mesh_600"]),
    "digital": (["flops_16", "flops_64"], ["flops_16", "flops_64"]),
    "short": (list(own_snaps.CASES), list(own_snaps.CASES)),
    "orbit": (["ring_5", "ring_11", "ring_11_c"], ["ring_5", "ring_11", "ring_11_c"]),
    "period": (["opamp_loop", "logic_clocked"], ["opamp_loop", "logic_clocked"]),
    "skew": (["skew_17", "skew_50"], ["skew_17", "skew_50", "skew_150"]),
}
for _edge in (1, 10, 50):
    GROUPS[f"edges_{_edge}"] = ([f"{n}_e{_edge}" for n in ("logic_1k", "sram_1k", "sampler_1k")], [f"{n}_e{_edge}" for n in ("logic_10k", "sram_10k")])
RECORD = os.path.join(HERE, "cases.json")
PS = 1e-12


def line(segments):
    """A driver of 100 ohm and an RC line: a long wire with nothing nonlinear on it."""
    d = compare.Description()
    d.vpulse("vin", "in", "0", *compare.PULSE)
    d.r("in", "n0", 100.0)
    for k in range(segments):
        d.r(f"n{k}", f"n{k + 1}", 20.0)
        d.c(f"n{k + 1}", "0", 0.5e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def supply_grid(side):
    """A supply grid of side x side points, 0.5 ohm and 20 fF each, fed at one corner, with sixteen loads of 200 ohm
    that each move by 0.2 V over 100 to 250 ps, at times of their own: ParaExp's circuit, many slow sources."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    for k in range(16):
        ramp = (100 + 10 * k) * PS
        d.vpulse(f"vl{k}", f"l{k}", "0", compare.SUPPLY, 1.0, (50 + 37 * k) * PS, ramp, ramp, 200 * PS, 4e-9)
    d.r("vdd", "p0_0", 0.1)
    for r in range(side):
        for c in range(side):
            d.c(f"p{r}_{c}", "0", 20e-15)
            if c:
                d.r(f"p{r}_{c - 1}", f"p{r}_{c}", 0.5)
            if r:
                d.r(f"p{r - 1}_{c}", f"p{r}_{c}", 0.5)
    for k in range(16):
        d.r(f"l{k}", f"p{side // 8 + (k // 4) * (side // 4)}_{side // 8 + (k % 4) * (side // 4)}", 200.0)
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def pulsed_mesh(rows, stages, segments, ohms=0.5):
    d = compare.grid(rows, stages, segments)
    d.sources = [(n, p, m, ("pulse", compare.PULSE) if n == "vin" else kind, ac) for n, p, m, kind, ac in d.sources]
    if ohms != 0.5:
        d.resistors = [(a, b, ohms if value == 0.5 else value) for a, b, value in d.resistors]
    return compare.with_analysis(d, ("tran", 10e-12, 1e-9))


def skew(pins):
    """Pins driven through 1 kohm by 50 ps ramps whose starts spread over 100 ps, twice; every pin drives an inverter."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    for k in range(pins):
        d.vpulse(f"vp{k}", f"p{k}", "0", 0.0, compare.SUPPLY, 50 * PS + 100 * PS * k / (pins - 1), 50 * PS, 50 * PS, 350 * PS, 2e-9)
        d.r(f"p{k}", f"a{k}", 1e3)
        d.c(f"a{k}", "0", 5e-15)
        d.inverter(f"a{k}", f"o{k}")
        d.c(f"o{k}", "0", 2e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 1e-9))


def opamp():
    """Five-transistor stage and a common-source second stage, compensated, as a follower that takes a 200 mV step and back."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vdc("vbias", "bias", "0", 0.55)
    d.vpulse("vin", "plus", "0", 0.55, 0.75, 0.2e-9, 20e-12, 20e-12, 1.8e-9, 4e-9)
    d.m("nch", 3.2, "tail", "bias", "0", "0")
    d.m("nch", 3.2, "mirror", "out", "tail", "0")
    d.m("nch", 3.2, "first", "plus", "tail", "0")
    d.m("pch", 1.6, "mirror", "mirror", "vdd", "vdd")
    d.m("pch", 1.6, "first", "mirror", "vdd", "vdd")
    d.m("pch", 6.4, "out", "first", "vdd", "vdd")
    d.m("nch", 6.4, "out", "bias", "0", "0")
    d.c("out", "zero", 10e-15)
    d.r("zero", "first", 1e3)
    d.c("out", "0", 5e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9))


def clocked():
    """`logic_100` with its eight clocks at one period of 400 ps, each at its own phase."""
    d = compare.logic(5, 6)
    period = 400e-12
    d.sources = [(n, p, m, ("pulse", (0.0, compare.SUPPLY, (20 + 40 * int(n[2:])) * PS, 20 * PS, 20 * PS, period / 2 - 20 * PS, period)) if n.startswith("vp") else kind, ac)
                 for n, p, m, kind, ac in d.sources]
    return compare.with_analysis(d, ("tran", 10e-12, 2e-9))


def one_ring(stages, load=0.0):
    """A free ring of inverters behind a NAND, `load` farads on every output."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("ven", "en", "0", 0.0, compare.SUPPLY, 20 * PS, 20 * PS, 20 * PS, 50e-9, 100e-9)
    d.nand2("en", f"s{stages - 1}", "s0")
    for k in range(1, stages):
        d.inverter(f"s{k - 1}", f"s{k}")
    if load:
        for k in range(stages):
            d.c(f"s{k}", "0", load)
    return compare.with_analysis(d, ("tran", 10e-12, stages * (0.8e-9 if not load else 1.6e-9)))


def at_supply(name, volts):
    """A case at another supply, every pulse that swings to the old one with it: a corner of a sweep."""
    d = cases_before(name)
    old = compare.SUPPLY
    turn = lambda kind: ("dc", volts) if kind == ("dc", old) else ("pulse", tuple(volts if v == old else v for v in kind[1][:2]) + tuple(kind[1][2:])) if kind[0] == "pulse" else kind
    d.sources = [(n, p, m, turn(kind), ac) for n, p, m, kind, ac in d.sources]
    return d


def flops(count):
    """A clock through four inverters to `ck`; `count` pins that behavioural flip-flops drive (r3-S2.cpp) through 1 kohm into inverters,
    a quarter of whose outputs are sensed and drive pins of their own."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vck", "c0", "0", 0.0, compare.SUPPLY, 100 * PS, 20 * PS, 20 * PS, 230 * PS, 500 * PS)
    for k in range(4):
        d.inverter(f"c{k}", "ck" if k == 3 else f"c{k + 1}")
    d.c("ck", "0", 10e-15)
    for k in range(count):
        d.vdc(f"vp{k}", f"p{k}", "0", 0.0)
        d.r(f"p{k}", f"g{k}", 1e3)
        d.inverter(f"g{k}", f"o{k}")
        d.c(f"o{k}", "0", 2e-15)
    for k in range(count // 4):
        d.vdc(f"va{k}", f"a{k}", "0", 0.0)
        d.r(f"a{k}", f"h{k}", 1e3)
        d.inverter(f"h{k}", f"q{k}")
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9))


EDGED = ("logic_1k", "sram_1k", "sampler_1k", "logic_10k", "sram_10k")


def edged(name, edge):
    d = cases_before(name)
    def turn(kind):
        if kind[0] != "pulse" or kind[1][3] > 25 * PS:
            return kind
        low, high, delay, rise, fall, width, period = kind[1]
        return ("pulse", (low, high, delay + (rise - edge) / 2, edge, edge, width + (rise - edge) / 2 + (fall - edge) / 2, period))
    d.sources = [(n, p, m, turn(kind), ac) for n, p, m, kind, ac in d.sources]
    return d


OWN = {"flops_16": lambda: flops(16), "flops_64": lambda: flops(64), "ring_5": lambda: one_ring(5), "ring_11": lambda: one_ring(11), "ring_11_c": lambda: one_ring(11, 5e-15), "opamp_loop": opamp, "logic_clocked": clocked, "line_200": lambda: line(200), "line_2k": lambda: line(2000), "grid_400": lambda: supply_grid(20), "grid_2k": lambda: supply_grid(45),
       "mesh_16": lambda: pulsed_mesh(4, 4, 2), "mesh_16_stiff": lambda: pulsed_mesh(4, 4, 2, 0.005),
       "skew_17": lambda: skew(17), "skew_50": lambda: skew(50), "skew_150": lambda: skew(150)}

cases_before = cases.describe
OWN.update(own_snaps.CASES)
OWN.update({f"{name}_e{edge}": (lambda name=name, edge=edge: edged(name, edge * PS)) for name in EDGED for edge in (1, 10, 50)})
OWN.update({f"{name}_v{mv}": (lambda name=name, mv=mv: at_supply(name, mv / 1000)) for name in ("logic_100", "sampler_100") for mv in range(850, 1301, 30)})
shared = cases.describe
cases.describe = lambda name: OWN[name]() if name in OWN else shared(name)


def make(names):
    record = json.load(open(RECORD)) if os.path.exists(RECORD) else {}
    cases.RECORD = RECORD
    for name in names or dict.fromkeys(n for sizes in GROUPS.values() for size in sizes for n in size):
        if not os.path.exists(os.path.join(cases.DATA, "cases", name + ".fine")):
            cases.make(name, False, record)


if __name__ == "__main__":
    if sys.argv[1:2] == ["make"]:
        make(sys.argv[2:])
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
