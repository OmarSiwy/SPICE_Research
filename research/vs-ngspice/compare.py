#!/usr/bin/env python3
"""ngspice 47 (what `NGSPICE` names) against the circuit core on the same circuits: one description
per case in; an ngspice deck and a core description written from it, both
simulators timed on this machine, their answers and counts compared, and one
JSON record per case out (`logs/<case>.json`).

Usage (from this directory, after `./build.sh`):
    python3 -I compare.py <case>... [runs=<n>] [+development] [+osdi] [+pin:<plan field>=<value>]... [logs=<folder>]
    # runs: processes per simulator (default 7); +development: also the development
    # driver; +osdi: also ngspice loading the same .va through OSDI; +pin: also the
    # release on one worker with that plan field pinned;
    # logs: where the records go, under this directory (default logs)
    python3 -I compare.py list
    python3 -I compare.py check    # that a run which stands still is refused

Each description is written once, below, and rendered twice: as an ngspice
deck (ngspice's built-in C BSIM4, LEVEL=54, on the bench's `.model` lines,
`.options klu`, every other option at ngspice's default) and as the core's
description, which `driver.zig` builds through the core's builder (the
Verilog-A BSIM4 of `models/bsim4va.va` through VerA, the same cards as the
bench, `bench/cards/*.zon`). Every transistor is the round-4 decks' inverter
cell (`pre_chain_bsim4_1k.sp`: 0.4/0.8 um by 0.1 um with junction areas).

Timing: each simulator runs `runs` times as a fresh process, alternating
ngspice, the core on one worker and the core on two workers, so load drifts
hit all three alike. Times are each program's own clock: ngspice's `rusage`
(netlist loading, expansion and parsing; total analysis time, which holds
CKTsetup, CKTtemp and the analysis), the driver's (parse; circuit build;
the spine's run, which holds planning, symbolic analysis and the solve).
The wall around each process is recorded too. The load average is read
before every case.
"""
import glob
import json
import math
import os
import random
import re
import statistics
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)  # `-I` leaves the script's own folder out
sys.dont_write_bytecode = True
import reference  # noqa: E402
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
LOGS = os.path.join(HERE, "logs")
NGSPICE = "/home/claude/work/r4/oracle/ng/bin/ngspice"
NGSPICE_OSDI = "/home/claude/work/ngosdi/ng/bin/ngspice"
NGSPICE_INSTR = "/home/claude/work/r4/oracle/ng-instr/ngspice"
OSDI_LIBRARY = os.path.join(HERE, "zig-out", "osdi", "bsim4va.osdi")
DRIVER = {
    "release": os.path.join(HERE, "zig-out", "release", "bin", "vs-driver"),
    "release_probe": os.path.join(HERE, "zig-out", "release-probe", "bin", "vs-driver"),
    "development": os.path.join(HERE, "zig-out", "development", "bin", "vs-driver"),
}
RELTOL, VNTOL = 1e-3, 1e-6
WATCHED = 24  # nodes a busy case watches, when so many swing
REFERENCE_STEP = 1e-12
SUPPLY = 1.2
# The round-4 decks' inverter cell (pre_chain_bsim4_1k.sp, subckt `inv`).
GEOMETRY = {
    "nch": {"w": 0.4e-6, "l": 0.1e-6, "ad": 0.1e-12, "as": 0.1e-12, "pd": 1.3e-6, "ps": 1.3e-6},
    "pch": {"w": 0.8e-6, "l": 0.1e-6, "ad": 0.2e-12, "as": 0.2e-12, "pd": 2.1e-6, "ps": 2.1e-6},
}
CARD_FILES = {"nch": "bsim4_nch.zon", "pch": "bsim4_pch.zon"}


def sized(card_name, micrometres):
    """The geometry of a transistor of any width, its junctions as the round-4 decks draw them."""
    key = card_name if micrometres == {"nch": 0.4, "pch": 0.8}[card_name] else f"{card_name}_{micrometres}"
    if key not in GEOMETRY:
        width = micrometres * 1e-6
        GEOMETRY[key] = {"w": width, "l": 0.1e-6, "ad": width * 0.25e-6, "as": width * 0.25e-6,
                         "pd": 2 * width + 0.5e-6, "ps": 2 * width + 0.5e-6}
    return key


def card_of(size):
    """The card a geometry's transistors use: `nch` or `pch`."""
    return size.split("_")[0]


def card(name):
    """The `.model` line and the bsim4va parameters of `bench/cards/<file>`."""
    text = open(os.path.join(ROOT, "bench", "cards", CARD_FILES[name])).read()
    line = re.search(r'\.line = "([^"]*)"', text).group(1)
    parameters = [(n, float(v)) for n, v in re.findall(r'\.name = "([^"]+)", \.value = ([^ ]+) \}', text)]
    return re.sub(r"^\.model\s+\S+", f".model {name}", line, flags=re.I), parameters


# Newton iterations a transient takes beyond ngspice's, by case, and why (docs/DECISIONS.md SC4):
# an iteration a FET voltage limit alone refused, or the wave-order start's last digits.
EXTRA_ITERATIONS = {"ring_1k": 2, "ring_10k": 3}
SWINGING = None  # the watch list of a case that watches the nodes that switch


class Description:
    """One circuit and its analysis, rendered for both simulators."""

    def __init__(self):
        self.nodes, self.known = [], set()
        self.sources, self.resistors, self.capacitors, self.inductors, self.transistors = [], [], [], [], []
        self.analysis, self.watch, self.nodesets = ("op",), [], []
        self.multiplier = 1  # parallel devices each transistor stands for

    def node(self, name):
        if name != "0" and name not in self.known:
            self.known.add(name)
            self.nodes.append(name)
        return name

    def vdc(self, name, plus, minus, volts, ac=None):
        self.sources.append((name, self.node(plus), self.node(minus), ("dc", volts), ac))

    def vpulse(self, name, plus, minus, low, high, delay, rise, fall, width, period):
        self.sources.append((name, self.node(plus), self.node(minus), ("pulse", (low, high, delay, rise, fall, width, period)), None))

    def r(self, a, b, ohms):
        self.resistors.append((self.node(a), self.node(b), ohms))

    def c(self, a, b, farads):
        self.capacitors.append((self.node(a), self.node(b), farads))

    def l(self, a, b, henries):
        self.inductors.append((self.node(a), self.node(b), henries))

    def m(self, card_name, width, drain, gate, source, bulk):
        """One transistor, `width` micrometres by 0.1."""
        self.transistors.append((sized(card_name, width), *(self.node(n) for n in (drain, gate, source, bulk))))

    def nand2(self, a, b, out):
        middle = f"{out}_x"
        self.m("pch", 0.8, out, a, "vdd", "vdd")
        self.m("pch", 0.8, out, b, "vdd", "vdd")
        self.m("nch", 0.8, out, a, middle, "0")
        self.m("nch", 0.8, middle, b, "0", "0")

    def nor2(self, a, b, out):
        middle = f"{out}_x"
        self.m("pch", 1.6, middle, a, "vdd", "vdd")
        self.m("pch", 1.6, out, b, middle, "vdd")
        self.m("nch", 0.4, out, a, "0", "0")
        self.m("nch", 0.4, out, b, "0", "0")

    def inverter(self, gate, out, vdd="vdd", vss="0"):
        self.transistors.append(("pch", self.node(out), self.node(gate), self.node(vdd), self.node(vdd)))
        self.transistors.append(("nch", out, gate, self.node(vss), self.node(vss)))

    def source_row(self, name):
        return [s[0] for s in self.sources].index(name)

    def core_text(self, step_max=0):
        """The core's description; `step_max` caps a transient's step, 0 leaves ngspice's own bound."""
        lines = [f"node {n}" for n in self.nodes]
        for name in sorted({t[0] for t in self.transistors}):
            used = sum(1 for t in self.transistors if t[0] == name)
            geometry = " ".join(f"{k}={v!r}" for k, v in GEOMETRY[name].items())
            parameters = " ".join(f"{k}={v!r}" for k, v in card(card_of(name))[1])
            lines.append(f"card {name} bsim4va {used} geometry {geometry} parameters {parameters}")
        for _, plus, minus, (kind, values), _ in self.sources:
            if kind == "dc":
                lines.append(f"vdc {plus} {minus} {values!r}")
            else:
                lines.append("vpulse " + " ".join([plus, minus] + [repr(v) for v in values]))
        lines += [f"r {a} {b} {ohms!r}" for a, b, ohms in self.resistors]
        lines += [f"c {a} {b} {farads!r}" for a, b, farads in self.capacitors]
        lines += [f"l {a} {b} {henries!r}" for a, b, henries in self.inductors]
        parallel = "" if self.multiplier == 1 else f" {self.multiplier}"
        lines += [f"m {t[0]} {t[1]} {t[2]} {t[3]} {t[4]}{parallel}" for t in self.transistors]
        lines += [f"nodeset {n} {volts!r}" for n, volts in self.nodesets]
        kind = self.analysis[0]
        if kind == "op":
            lines.append("op")
        elif kind == "tran":
            lines.append(f"tran {self.analysis[1]!r} {self.analysis[2]!r}" + (f" {step_max!r}" if step_max else ""))
        elif kind == "dc":
            _, source, start, stop, step = self.analysis
            lines.append(f"dc {self.source_row(source)} {start!r} {stop!r} {step!r}")
        else:
            _, source, per_decade, start, stop = self.analysis
            lines.append(f"ac {self.source_row(source)} {per_decade} {start!r} {stop!r}")
        if self.watch:
            lines.append("watch " + " ".join(self.watch))
        return "\n".join(lines) + "\n"

    def ngspice_deck(self, out, flavor="builtin", osdi=None, fine=False, options="", step_max=0):
        """The deck; `flavor` is `builtin` (C BSIM4) or `osdi` (the same `.va` through OSDI).
        `fine` is a transient's reference: steps of at most `REFERENCE_STEP`, tolerances a tenth.
        `options` are added to the deck's, and `step_max` caps a transient's step."""
        if fine:
            options, step_max = " reltol=1e-4 vntol=1e-7", REFERENCE_STEP
        lines = ["* generated by research/vs-ngspice/compare.py"]
        for name in ("nch", "pch"):
            line, parameters = card(name)
            if flavor == "builtin":
                lines.append(line)
            else:
                lines.append(f".model {name} bsim4va " + " ".join(f"{k}={v!r}" for k, v in parameters))
        for name, plus, minus, (kind, values), ac in self.sources:
            if kind == "dc":
                text = f"{name} {plus} {minus} dc {values!r}"
            else:
                text = f"{name} {plus} {minus} pulse(" + " ".join(repr(v) for v in values) + ")"
            if ac is not None:
                text += f" ac {ac!r}"
            lines.append(text)
        lines += [f"r{k} {a} {b} {ohms!r}" for k, (a, b, ohms) in enumerate(self.resistors)]
        lines += [f"c{k} {a} {b} {farads!r}" for k, (a, b, farads) in enumerate(self.capacitors)]
        lines += [f"l{k} {a} {b} {henries!r}" for k, (a, b, henries) in enumerate(self.inductors)]
        prefix = "m" if flavor == "builtin" else "n"
        for k, (name, d, g, s, b) in enumerate(self.transistors):
            geometry = " ".join(f"{key}={value!r}" for key, value in GEOMETRY[name].items())
            parallel = "" if self.multiplier == 1 else f" m={self.multiplier}"
            lines.append(f"{prefix}{k} {d} {g} {s} {b} {card_of(name)} {geometry}{parallel}")
        lines += [f".nodeset v({n})={volts!r}" for n, volts in self.nodesets]
        lines += [".options klu" + options, ".control", "set wr_singlescale", "set wr_vecnames", "option numdgt=17"]
        if flavor == "osdi":
            lines.append(f"pre_osdi {osdi}")
        kind = self.analysis[0]
        if kind == "op":
            lines += ["op", "rusage all", "print all"]
        elif kind == "tran":
            lines += [f"tran {self.analysis[1]!r} {self.analysis[2]!r}" + (f" 0 {step_max!r}" if step_max else ""), "rusage all"]
            lines.append(f"wrdata {out} " + " ".join(f"v({n})" for n in self.watch))
        elif kind == "dc":
            _, source, start, stop, step = self.analysis
            lines += [f"dc {source} {start!r} {stop!r} {step!r}", "rusage all"]
            lines.append(f"wrdata {out} " + " ".join(f"v({n})" for n in self.watch))
        else:
            _, source, per_decade, start, stop = self.analysis
            lines += [f"ac dec {per_decade} {start!r} {stop!r}", "rusage all"]
            for k, n in enumerate(self.watch):
                lines += [f"let re{k} = real(v({n}))", f"let im{k} = imag(v({n}))"]
            lines.append(f"wrdata {out} " + " ".join(f"re{k} im{k}" for k in range(len(self.watch))))
        lines += ["quit", ".endc", ".end"]
        return "\n".join(lines) + "\n"

    def size(self):
        return {"transistors": len(self.transistors), "nodes": len(self.nodes), "resistors": len(self.resistors),
                "capacitors": len(self.capacitors)}


# ---- the circuits ----

PULSE = (0.0, SUPPLY, 0.1e-9, 50e-12, 50e-12, 0.45e-9, 1e-9)


def chain(stages, pulse, segments=0, vin=0.0):
    """`stages` inverters in a row from `in`, optionally through an RC
    ladder of `segments` (50 ohm, 2 fF each, the bench's `parasitics.ladder`)
    into every stage after the first: `circuits.cmosChain`'s structure."""
    d = Description()
    d.vdc("vdd", "vdd", "0", SUPPLY)
    if pulse:
        d.vpulse("vin", "in", "0", *PULSE)
    else:
        d.vdc("vin", "in", "0", vin)
    drive = "in"
    for stage in range(stages):
        gate = drive
        if stage > 0:
            for segment in range(segments):
                wire = f"w{stage}_{segment}"
                d.r(gate, wire, 50.0)
                d.c(wire, "0", 2e-15)
                gate = wire
        d.inverter(gate, f"o{stage}")
        drive = f"o{stage}"
    picks = sorted({0, 1, 2, stages // 2, stages - 1})
    d.watch = [f"o{k}" for k in picks]
    return d


def grid(rows, stages, segments):
    """`circuits.cmosGrid`'s structure: `rows` chains of `stages` inverters,
    each stage on its own point of a vdd mesh and a vss mesh (0.5 ohm
    segments, 20 fF a point), RC wires (50 ohm, 1 fF) between stages
    coupled row to row by 0.5 fF, every input at 0 V."""
    d = Description()
    d.vdc("vdd", "pv0_0", "0", SUPPLY)
    d.vdc("vss", "pg0_0", "0", 0.0)
    d.vdc("vin", "in", "0", 0.0)
    for plane in ("pv", "pg"):
        for row in range(rows):
            for column in range(stages):
                point = f"{plane}{row}_{column}"
                d.c(point, "0", 20e-15)
                if column > 0:
                    d.r(f"{plane}{row}_{column - 1}", point, 0.5)
                if row > 0:
                    d.r(f"{plane}{row - 1}_{column}", point, 0.5)
    previous = {}
    for row in range(rows):
        current = {}
        drive = "in"
        for stage in range(stages):
            gate = drive
            if stage > 0:
                for segment in range(segments):
                    wire = f"w{row}_{stage}_{segment}"
                    d.r(gate, wire, 50.0)
                    d.c(wire, "0", 1e-15)
                    current[(stage, segment)] = wire
                    if row > 0:
                        d.c(previous[(stage, segment)], wire, 0.5e-15)
                    gate = wire
            out = f"o{row}_{stage}"
            d.inverter(gate, out, vdd=f"pv{row}_{stage}", vss=f"pg{row}_{stage}")
            drive = out
        previous = current
    return d


def pulsed_mesh(rows, stages, segments, ohms=0.5):
    """`grid` with its input switching and `ohms` a mesh segment: rails that no
    source holds move under every transistor."""
    d = grid(rows, stages, segments)
    d.sources = [(name, plus, minus, ("pulse", PULSE) if name == "vin" else kind, ac) for name, plus, minus, kind, ac in d.sources]
    d.resistors = [(a, b, ohms if value == 0.5 else value) for a, b, value in d.resistors]
    d.watch = SWINGING
    return d


def inverting_chain(stages):
    """`stages` inverting amplifiers in a row, each an inverter with 10 kohm
    in and 10 kohm of feedback (a gain near -1 at low frequency) and 5 fF on
    its output; the input at 0.55 V carries the AC source."""
    d = Description()
    d.vdc("vdd", "vdd", "0", SUPPLY)
    d.vdc("vin", "in", "0", 0.55, ac=1.0)
    previous = "in"
    for stage in range(stages):
        a, out = f"a{stage}", f"o{stage}"
        d.r(previous, a, 10e3)
        d.r(out, a, 10e3)
        d.inverter(a, out)
        d.c(out, "0", 5e-15)
        previous = out
    picks = sorted({0, stages // 2, stages - 1})
    d.watch = [f"o{k}" for k in picks]
    return d


def common_source():
    """The AC fixture's amplifier (`tests/fixtures/ngspice_ac.py`): one nMOS,
    its gate at 0.8 V with the AC source, 10 kohm from 1.2 V, 10 fF."""
    d = Description()
    d.vdc("vdd", "vdd", "0", SUPPLY)
    d.vdc("vg", "g", "0", 0.8, ac=1.0)
    d.r("vdd", "out", 10e3)
    d.c("out", "0", 10e-15)
    d.transistors.append(("nch", d.node("out"), "g", "0", "0"))
    d.watch = ["out"]
    return d


def rings(count):
    """`count` free-running ring oscillators of 21 to 31 stages, no two
    neighbours of one length: a NAND holds each still until `en` rises at 50 ps."""
    d = Description()
    d.vdc("vdd", "vdd", "0", SUPPLY)
    d.vpulse("ven", "en", "0", 0.0, SUPPLY, 50e-12, 20e-12, 20e-12, 50e-9, 100e-9)
    for ring in range(count):
        stages = 21 + 2 * (ring % 6)
        d.nand2("en", f"r{ring}s{stages - 1}", f"r{ring}s0")
        for stage in range(1, stages):
            d.inverter(f"r{ring}s{stage - 1}", f"r{ring}s{stage}")
    d.watch = sorted({"r0s0", "r0s10", f"r{count - 1}s0", f"r{count - 1}s10"})
    return d


def logic(layers, width, seed=1):
    """Random logic: `layers` of `width` gates (NAND, NOR, inverter), each
    reading the two layers before it, from eight clocks of unlike periods."""
    pick = random.Random(seed)
    d = Description()
    d.vdc("vdd", "vdd", "0", SUPPLY)
    clocks = []
    for k in range(8):
        period = 200e-12 * (k + 2)
        d.vpulse(f"vp{k}", f"p{k}", "0", 0.0, SUPPLY, (20 + 10 * k) * 1e-12, 20e-12, 20e-12, period / 2 - 20e-12, period)
        clocks.append(f"p{k}")
    before, last = clocks, clocks
    for layer in range(layers):
        outputs = [f"g{layer}_{k}" for k in range(width)]
        for out in outputs:
            a, b, gate = pick.choice(last), pick.choice(last + before), pick.random()
            if gate < 0.45 and a != b:
                d.nand2(a, b, out)
            elif gate < 0.75 and a != b:
                d.nor2(a, b, out)
            else:
                d.inverter(a, out)
        before, last = last, outputs
    d.watch = SWINGING
    return d


def sram(rows, columns):
    """A 6T array: the bit lines precharged, row 0 read (0.3 to 0.6 ns), then
    row 1 written against what it holds. Every cell holds a one by nodeset."""
    d = Description()
    d.vdc("vdd", "vdd", "0", SUPPLY)
    d.vpulse("vread", "read", "0", SUPPLY, 0.0, 0.3e-9, 20e-12, 20e-12, 0.3e-9, 10e-9)
    d.vpulse("vwrite", "write", "0", SUPPLY, 0.0, 0.7e-9, 20e-12, 20e-12, 0.25e-9, 10e-9)
    d.vpulse("vwe", "we", "0", 0.0, SUPPLY, 0.68e-9, 20e-12, 20e-12, 0.3e-9, 10e-9)
    d.vpulse("vpre", "pre", "0", 0.0, SUPPLY, 0.25e-9, 20e-12, 20e-12, 0.8e-9, 10e-9)
    for row in range(rows):
        line = {0: "read", 1: "write"}.get(row, "vdd")
        d.m("pch", 6.4, f"wl{row}", line, "vdd", "vdd")
        d.m("nch", 3.2, f"wl{row}", line, "0", "0")
    for column in range(columns):
        bit, complement = f"bl{column}", f"blb{column}"
        d.m("pch", 3.2, bit, "pre", "vdd", "vdd")
        d.m("pch", 3.2, complement, "pre", "vdd", "vdd")
        d.m("pch", 1.6, bit, "pre", complement, "vdd")
        d.m("nch", 12.8, bit, "we", "0", "0")
        for row in range(rows):
            q, qb = f"q{row}_{column}", f"qb{row}_{column}"
            d.m("pch", 0.4, q, qb, "vdd", "vdd")
            d.m("nch", 0.6, q, qb, "0", "0")
            d.m("pch", 0.4, qb, q, "vdd", "vdd")
            d.m("nch", 0.6, qb, q, "0", "0")
            d.m("nch", 0.4, bit, f"wl{row}", q, "0")
            d.m("nch", 0.4, complement, f"wl{row}", qb, "0")
            d.nodesets += [(q, SUPPLY), (qb, 0.0)]
    d.watch = SWINGING
    return d


def sampler(channels):
    """A switching analog block, `channels` alike but for their reference: a
    transmission gate samples a slow ramp onto 10 fF, a five-transistor
    follower buffers it, a clocked comparator (StrongARM) decides it against
    a tap of a resistor ladder, and a NAND latch keeps the decision."""
    d = Description()
    d.vdc("vdd", "vdd", "0", SUPPLY)
    d.vdc("vbias", "bias", "0", 0.5)
    d.vpulse("vin", "in", "0", 0.45, 0.85, 0.05e-9, 1.8e-9, 0.1e-9, 0.1e-9, 10e-9)
    d.vpulse("vck", "ck", "0", 0.0, SUPPLY, 0.25e-9, 20e-12, 20e-12, 0.23e-9, 0.5e-9)
    d.vpulse("vckb", "ckb", "0", SUPPLY, 0.0, 0.25e-9, 20e-12, 20e-12, 0.23e-9, 0.5e-9)
    d.r("vdd", "t0", 2e3)
    d.r(f"t{channels - 1}", "0", 2e3)
    for k in range(channels):
        if k > 0:
            d.r(f"t{k - 1}", f"t{k}", 2e3 / channels)
        held, follow, tail, mirror = f"h{k}", f"f{k}", f"ft{k}", f"fm{k}"
        d.m("nch", 0.8, "in", "ckb", held, "0")
        d.m("pch", 1.6, "in", "ck", held, "vdd")
        d.c(held, "0", 10e-15)
        d.m("nch", 0.8, tail, "bias", "0", "0")
        d.m("nch", 1.6, mirror, held, tail, "0")
        d.m("nch", 1.6, follow, follow, tail, "0")
        d.m("pch", 0.8, mirror, mirror, "vdd", "vdd")
        d.m("pch", 0.8, follow, mirror, "vdd", "vdd")
        d.c(follow, "0", 5e-15)
        foot, left, right, plus, minus = f"cf{k}", f"cl{k}", f"cr{k}", f"cp{k}", f"cm{k}"
        d.m("nch", 1.6, foot, "ck", "0", "0")
        d.m("nch", 1.6, left, follow, foot, "0")
        d.m("nch", 1.6, right, f"t{k}", foot, "0")
        d.m("nch", 0.8, minus, plus, left, "0")
        d.m("nch", 0.8, plus, minus, right, "0")
        for out, other in ((minus, plus), (plus, minus)):
            d.m("pch", 0.8, out, other, "vdd", "vdd")
            d.m("pch", 0.8, out, "ck", "vdd", "vdd")
        d.m("pch", 0.8, left, "ck", "vdd", "vdd")
        d.m("pch", 0.8, right, "ck", "vdd", "vdd")
        d.nand2(minus, f"qb{k}", f"q{k}")
        d.nand2(plus, f"q{k}", f"qb{k}")
        d.nodesets += [(f"q{k}", 0.0), (f"qb{k}", SUPPLY)]
    middle = channels // 2
    d.watch = ["h0", "f0", "q0", f"h{middle}", f"f{middle}", f"q{middle}", f"cp{middle}", f"t{middle}"]
    return d


def rc():
    """10 kohm into 1 fF: a time constant of 10 ps, the print step."""
    d = Description()
    d.vpulse("vin", "in", "0", *PULSE)
    d.r("in", "out", 1e4)
    d.c("out", "0", 1e-15)
    d.watch = ["out"]
    return d


def rlc():
    """100 ohm, 10 nH and 100 fF in series: rings at 5 GHz, damped by 0.16."""
    d = Description()
    d.vpulse("vin", "in", "0", *PULSE)
    d.r("in", "coil", 100.0)
    d.l("coil", "out", 10e-9)
    d.c("out", "0", 100e-15)
    d.watch = ["out"]
    return d


def ladder(segments):
    """An RC line of `segments` pieces, 200 ohm and 2 fF each."""
    d = Description()
    d.vpulse("vin", "in", "0", *PULSE)
    before = "in"
    for k in range(segments):
        d.r(before, f"n{k}", 200.0)
        d.c(f"n{k}", "0", 2e-15)
        before = f"n{k}"
    d.watch = ["n0", f"n{segments // 2}", f"n{segments - 1}"]
    return d


def one_transistor():
    """One BSIM4 transistor under a 5 kohm load, its gate behind 2 kohm: every charge
    of the model moves, and the circuit is small enough for an integrator of its own."""
    d = Description()
    d.vdc("vdd", "vdd", "0", SUPPLY)
    d.vpulse("vin", "in", "0", *PULSE)
    d.r("in", "gate", 2e3)
    d.r("vdd", "drain", 5e3)
    d.c("drain", "0", 1e-15)
    d.transistors.append(("nch", "drain", d.node("gate"), "0", "0"))
    d.watch = ["gate", "drain"]
    return d


def multiplied(d, multiplier):
    """The same circuit with every transistor `multiplier` in parallel (`m=`)."""
    d.multiplier = multiplier
    return d


def shuffled(d, seed=1):
    """The same circuit with its nodes and elements declared in a random
    order, as an extractor writes them: ngspice numbers a node where it first
    meets it, the core where it is declared, so both see the shuffle."""
    order = random.Random(seed)
    for declared in (d.nodes, d.resistors, d.capacitors, d.transistors):
        order.shuffle(declared)
    return d


def with_analysis(d, analysis):
    d.analysis = analysis
    return d


CASES = {
    "op_chain_100": lambda: chain(50, False),
    "op_chain_1k": lambda: chain(500, False),
    "op_chain_10k": lambda: chain(5000, False),
    "tran_chain_100": lambda: with_analysis(chain(50, True), ("tran", 10e-12, 2e-9)),
    "tran_chain_1k": lambda: with_analysis(chain(500, True), ("tran", 10e-12, 2e-9)),
    "tran_chain_10k": lambda: with_analysis(chain(5000, True), ("tran", 10e-12, 2e-9)),
    "tran_post_200": lambda: with_analysis(chain(100, True, segments=10), ("tran", 10e-12, 2e-9)),
    "tran_post_2k": lambda: with_analysis(chain(1000, True, segments=10), ("tran", 10e-12, 2e-9)),
    "dc_sweep_64": lambda: with_analysis(chain(50, False), ("dc", "vin", 0.0, SUPPLY, SUPPLY / 63)),
    "dc_sweep_1024": lambda: with_analysis(chain(50, False), ("dc", "vin", 0.0, SUPPLY, SUPPLY / 1023)),
    "ac_cs_1001": lambda: with_analysis(common_source(), ("ac", "vg", 200, 1e6, 1e11)),
    "ac_amp_100": lambda: with_analysis(inverting_chain(50), ("ac", "vin", 200, 1e6, 1e11)),
    "op_mesh_1k": lambda: grid(24, 24, 4),
    # The busy set: most transistors move at once, where the thirteen above are quiet.
    "ring_100": lambda: with_analysis(rings(2), ("tran", 10e-12, 2e-9)),
    "ring_1k": lambda: with_analysis(rings(18), ("tran", 10e-12, 2e-9)),
    "ring_10k": lambda: with_analysis(rings(186), ("tran", 10e-12, 1e-9)),
    "logic_100": lambda: with_analysis(logic(5, 6), ("tran", 10e-12, 2e-9)),
    "logic_1k": lambda: with_analysis(logic(12, 25), ("tran", 10e-12, 2e-9)),
    "logic_10k": lambda: with_analysis(logic(24, 125), ("tran", 10e-12, 0.36e-9)),
    "sram_100": lambda: with_analysis(sram(4, 3), ("tran", 10e-12, 1e-9)),
    "sram_1k": lambda: with_analysis(sram(16, 10), ("tran", 10e-12, 1e-9)),
    "sram_10k": lambda: with_analysis(sram(64, 26), ("tran", 10e-12, 1e-9)),
    "sampler_100": lambda: with_analysis(sampler(4), ("tran", 10e-12, 2e-9)),
    "sampler_1k": lambda: with_analysis(sampler(37), ("tran", 10e-12, 2e-9)),
    "sampler_10k": lambda: with_analysis(sampler(370), ("tran", 10e-12, 1e-9)),
    # Supply meshes under a switching input: the first of 32 transistors, then 100 times stiffer.
    "mesh_16": lambda: with_analysis(pulsed_mesh(4, 4, 2), ("tran", 10e-12, 1e-9)),
    "mesh_16_stiff": lambda: with_analysis(pulsed_mesh(4, 4, 2, ohms=0.005), ("tran", 10e-12, 1e-9)),
    "mesh_100": lambda: with_analysis(pulsed_mesh(8, 8, 4), ("tran", 10e-12, 1e-9)),
    "mesh_600": lambda: with_analysis(pulsed_mesh(18, 18, 4), ("tran", 10e-12, 1e-9)),
    # Circuits with an answer from outside both simulators (`exact.py`).
    "rc": lambda: with_analysis(rc(), ("tran", 10e-12, 1e-9)),
    "rlc": lambda: with_analysis(rlc(), ("tran", 10e-12, 1e-9)),
    "ladder_20": lambda: with_analysis(ladder(20), ("tran", 10e-12, 1e-9)),
    "one_transistor": lambda: with_analysis(one_transistor(), ("tran", 10e-12, 1e-9)),
    # Every transistor four in parallel: ngspice keeps one device's charge.
    "logic_100_m4": lambda: multiplied(CASES["logic_100"](), 4),
    # Two of the thirteen with every declaration in a random order.
    "tran_post_200_shuffled": lambda: shuffled(CASES["tran_post_200"]()),
    "op_mesh_1k_shuffled": lambda: shuffled(CASES["op_mesh_1k"]()),
}


# ---- running ----

def load():
    return open("/proc/loadavg").read().split()[:3]


def run_ngspice(binary, deck, work, tag):
    """One fresh ngspice process: its rusage fields, its log, its process wall."""
    path = os.path.join(work, f"{tag}.cir")
    with open(path, "w") as handle:
        handle.write(deck)
    started = time.perf_counter()
    done = subprocess.run([binary, "-b", path], capture_output=True, text=True, cwd=work)
    log = done.stdout + "\n" + done.stderr
    wall = time.perf_counter() - started
    if done.returncode != 0:
        raise SystemExit(f"ngspice failed on {tag}:\n{done.stdout[-3000:]}\n{done.stderr[-3000:]}")
    fields = {}
    for line in done.stdout.splitlines():
        match = re.match(r"^([A-Za-z][A-Za-z ,\-]+?)(?: \(seconds\))? = ([-+0-9.eE]+)\s*$", line.strip())
        if match:
            fields[match.group(1)] = float(match.group(2))
    return {"wall": wall, "rusage": fields, "log": log}


def run_core(variant, description, work, tag, workers, repeats=1, pins=(), seconds=None):
    """One process of the core; past `seconds`, status `stopped` and nothing else."""
    path = os.path.join(work, f"{tag}.txt")
    if not os.path.exists(path):
        with open(path, "w") as handle:
            handle.write(description)
    answers = os.path.join(work, f"{tag}.{variant}.{workers}.out")
    started = time.perf_counter()
    try:
        done = subprocess.run([DRIVER[variant], path, answers, f"workers={workers}", f"repeats={repeats}", *pins],
                              capture_output=True, text=True, timeout=seconds)
    except subprocess.TimeoutExpired:
        return {"status": "stopped", "rows": []}
    wall = time.perf_counter() - started
    if done.returncode != 0:
        raise SystemExit(f"the core failed on {tag}: {done.stderr[-3000:]}")
    return parse_core(open(answers).read()) | {"wall": wall}


def parse_core(text):
    out = {"regions": {}, "rows": [], "plan": [], "evaluations": []}
    in_plan = False
    for line in text.splitlines():
        fields = line.split()
        head = fields[0]
        if head == "plan":
            in_plan = True
        elif head == "result":
            in_plan = False
            out["points"] = int(fields[2])
            out["complex"] = fields[4] == "true"
        elif in_plan:
            out["plan"].append(line)
        elif head in ("parse_ns", "build_ns", "unknowns", "workers"):
            out[head] = int(fields[1])
        elif head == "run_ns":
            out["run_ns"] = [int(v) for v in fields[1:]]
        elif head == "status":
            out["status"] = fields[1]
        elif head == "iterations":
            out["iterations"] = [int(v) for v in fields[1:]]
        elif head == "steps":
            out["steps"] = {fields[k]: int(fields[k + 1]) for k in range(1, len(fields), 2)}
        elif head == "krylov":
            out["krylov"] = " ".join(fields[1:])
        elif head == "continuation":
            out.setdefault("continuation", []).append(" ".join(fields[1:]))
        elif head == "evaluation":
            out["evaluations"].append({"model": fields[1], "path": fields[2], "instances": int(fields[3]), "kind": fields[4]})
        elif head == "ledger_row":
            out.setdefault("ledger_rows", []).append([int(v) for v in fields[1:]])
        elif head == "region":
            out["regions"][fields[1]] = [int(v) for v in fields[2:]]
        elif head == "columns":
            out["columns"] = fields[2:] if fields[1] == "all" else fields[1:]
        elif head == "row":
            out["rows"].append([float(v) for v in fields[1:]])
    return out


def ngspice_answers(description, result, out_path):
    """ngspice's answers in the core's column names."""
    kind = description.analysis[0]
    if kind == "op":
        values = {}
        for line in result["log"].splitlines():
            match = re.match(r"^(\S+) = ([-+0-9.eE]+)$", line.strip())
            if match and "#" not in match.group(1) and match.group(1) in description.known:
                values[f"v({match.group(1)})"] = float(match.group(2))
        return values
    with open(out_path) as handle:
        rows = [line.split() for line in handle.read().splitlines() if line.strip()]
    return [[float(v) for v in row] for row in rows[1:]]


# ---- comparing ----

def compare_counts(name, ngspice, core):
    """Whether a transient took ngspice's points and rejections, and its
    iterations plus at most the case's known extras."""
    extra = core["steps"]["iterations"] - int(ngspice["transient_iterations"])
    return {"points": core["points"] - int(ngspice["accepted"]), "rejected": core["steps"]["rejected"] - int(ngspice["rejected"]),
            "iterations": extra, "agree": core["points"] == int(ngspice["accepted"]) and
            core["steps"]["rejected"] == int(ngspice["rejected"]) and 0 <= extra <= EXTRA_ITERATIONS.get(name, 0)}


def refuse_still(name, theirs, ours, rival="ngspice"):
    """No time against a rival whose answer was not looked at. Refuses a comparison of two runs, rows of a scale and then the
    watched nodes, where one of them moves a node less than half as far as the other does, a node's move counted from a
    hundredth of the largest. Three times a rival, or we, had stood still and been timed: a ring with its load taken out, a
    channel never reversed, ngspice 47's HFET1 chain at a wrong operating point (docs/DECISIONS.md M17)."""
    swings = [[max(column) - min(column) for column in list(zip(*rows))[1:]] for rows in (theirs, ours)]
    least = 0.01 * max(map(max, swings))
    if least == 0:
        raise SystemExit(f"{name}: nothing moves in either run, so their times say nothing")
    for node, (their, our) in enumerate(zip(*swings), 1):
        if max(their, our) > least and min(their, our) < 0.5 * max(their, our):
            raise SystemExit(f"{name}: watched node {node} moves by {their:.3g} V in {rival} and by {our:.3g} V here: look at the waveforms before the times")


def check():
    """`refuse_still` lets two alike through and stops a rival that stands still, ours that does, and a pair that both do."""
    wave = [[k, (k % 7) / 6, 1e-6 * k] for k in range(50)]
    still = [[k, 0.2, 0.0] for k in range(50)]
    refuse_still("alike", wave, [[t, 0.9 * v, w] for t, v, w in wave])
    for theirs, ours in ((still, wave), (wave, still), (still, still)):
        try:
            refuse_still("still", theirs, ours)
        except SystemExit:
            continue
        raise AssertionError("a run that stands still was compared")
    print("refuse_still: right")


def watch_swinging(description, work, name):
    """For a case that watches what switches: one ngspice run with every node
    kept picks `WATCHED` nodes, spread over the declared order, among those
    that swing over more than half the supply, or all of them when fewer do."""
    if description.watch is not SWINGING:
        return
    out = os.path.join(work, f"{name}.all")
    description.watch = list(description.nodes)
    rows = ngspice_answers(description, run_ngspice(NGSPICE, description.ngspice_deck(out), work, f"{name}_all"), out)
    swings = [max(column) - min(column) for column in list(zip(*rows))[1:]]
    moving = [node for node, swing in zip(description.nodes, swings) if swing > SUPPLY / 2]
    if not moving:
        raise SystemExit(f"no node of {name} swings over half the supply")
    count = min(WATCHED, len(moving))
    description.watch = [moving[k * len(moving) // count] for k in range(count)]


def compare(description, ng, core):
    kind = description.analysis[0]
    if kind == "op":
        core_values = dict(zip(core["columns"], core["rows"][0]))
        worst, bound_worst = 0.0, 0.0
        for name, want in ng.items():
            got = core_values[name]
            worst = max(worst, abs(got - want))
            bound_worst = max(bound_worst, abs(got - want) / (RELTOL * abs(want) + VNTOL))
        return {"nodes": len(ng), "max_volts": worst, "max_over_acceptance": bound_worst, "agree": bound_worst <= 1.0}
    if kind == "ac":
        worst, worst_db, worst_degrees = 0.0, 0.0, 0.0
        if len(ng) != len(core["rows"]):
            return {"agree": False, "why": f"{len(ng)} frequencies against {len(core['rows'])}"}
        for a, b in zip(ng, core["rows"]):
            if abs(a[0] - b[0]) > 1e-9 * a[0]:
                return {"agree": False, "why": f"frequency {a[0]} against {b[0]}"}
            for k in range(len(description.watch)):
                want = complex(a[1 + 2 * k], a[2 + 2 * k])
                got = complex(b[2 + 2 * k], b[3 + 2 * k])
                worst = max(worst, abs(got - want) / abs(want))
                worst_db = max(worst_db, abs(20 * math.log10(abs(got) / abs(want))))
                worst_degrees = max(worst_degrees, abs(math.degrees(math.atan2((got / want).imag, (got / want).real))))
        return {"frequencies": len(ng), "max_relative": worst, "max_db": worst_db, "max_degrees": worst_degrees,
                "agree": worst <= 1e-3}
    # tran and dc: the scale column then the watched nodes, on each side.
    rows = core["rows"]
    same_grid = len(ng) == len(rows) and all(
        abs(a[0] - b[0]) <= 1e-6 * abs(a[0]) + 1e-21 for a, b in zip(ng, rows))
    watched = range(1, 1 + len(description.watch))
    if same_grid:
        worst = max(abs(b[k] - a[k]) for a, b in zip(ng, rows) for k in watched)
    else:
        times = [row[0] for row in rows]
        worst = max(abs(reference.value_at(rows, times, a[0], k) - a[k]) for a in ng for k in watched)
    bound = RELTOL * SUPPLY + VNTOL
    return {"points_ngspice": len(ng), "points_core": len(rows), "same_grid": same_grid,
            "max_volts": worst, "agree": worst <= bound}


def median_spread(values):
    ordered = sorted(values)
    return {"median": statistics.median(ordered), "min": ordered[0], "max": ordered[-1], "n": len(ordered),
            "values": list(values)}


def ngspice_seconds(result):
    usage = result["rusage"]
    parse = sum(usage.get(k, 0.0) for k in ("Netlist loading time", "Subckt and Param expansion time", "Netlist parsing time"))
    return parse, usage["Total analysis time"]


def bsim4_instr(log):
    """BSIM4's load time and instances visited per mode, from `ng-instr`'s ORACLE lines."""
    out = {}
    for mode in ("dc", "tran"):
        load = re.search(rf"ORACLE dev mode={mode} name=BSIM4 calls=(\d+) sec=([0-9.]+)", log)
        visited = re.search(rf"ORACLE bsim4 mode={mode} inst_initpred=(\d+) inst_other=(\d+)", log)
        if load and visited:
            instances = int(visited.group(1)) + int(visited.group(2))
            out[mode] = {"loads": int(load.group(1)), "seconds": float(load.group(2)), "instances": instances,
                         "ns_per_instance": 1e9 * float(load.group(2)) / max(instances, 1)}
    return out


def core_summary(runs_of):
    last = runs_of[-1]
    build = [r["build_ns"] * 1e-9 for r in runs_of]
    spine = [r["run_ns"][0] * 1e-9 for r in runs_of]
    parse = [r["parse_ns"] * 1e-9 for r in runs_of]
    return {
        "parse_s": median_spread(parse), "build_s": median_spread(build), "run_s": median_spread(spine),
        "build_run_s": median_spread([b + s for b, s in zip(build, spine)]),
        "process_wall_s": median_spread([r["wall"] for r in runs_of]),
        "status": last["status"], "iterations": last["iterations"], "steps": last["steps"],
        "continuation": last.get("continuation"), "unknowns": last["unknowns"], "points": last["points"],
        "plan": last["plan"], "evaluations": last["evaluations"],
    }


def profile(variant, description, work, name, pins=()):
    """One run with the probe in, one worker: the regions of a cold run."""
    result = run_core(variant, description.core_text(), work, name + "_probe", 1, pins=pins)
    return {"regions": result["regions"], "ledger_rows": result.get("ledger_rows"), "iterations": result["iterations"], "steps": result["steps"],
            "run_s": result["run_ns"][0] * 1e-9, "continuation": result.get("continuation")}


def measure(name, runs, extras):
    description = CASES[name]()
    kind = description.analysis[0]
    record = {"case": name, "size": description.size(), "analysis": list(description.analysis),
              "load_before": load(), "runs": runs, "machine": machine()}
    # What the core runs, interleaved with ngspice: the release on one and two
    # workers; an operating point also with the continuation ladder pinned
    # (ngspice's own algorithm: Newton from zero, then gmin and source
    # stepping); the development path when asked.
    variants = {"core_1": ("release", 1, ()), "core_2": ("release", 2, ())}
    if kind == "op":
        variants["core_1_continuation"] = ("release", 1, ("initialiser=continuation",))
    if "+development" in extras:
        variants["core_1_development"] = ("development", 1, ())
    for extra in sorted(extras):
        if extra.startswith("+pin:"):
            variants["core_1_" + extra[5:].replace("=", "_")] = ("release", 1, (extra[5:],))
    with tempfile.TemporaryDirectory() as work:
        watch_swinging(description, work, name)
        ng_out = os.path.join(work, "ng.txt")
        deck = description.ngspice_deck(ng_out)
        record["deck_lines"] = deck.count("\n")
        record["watched"] = len(description.watch)
        core_text = description.core_text()
        with open(os.path.join(work, f"{name}.txt"), "w") as handle:
            handle.write(core_text)
        ng_runs, osdi_runs = [], []
        core_runs = {key: [] for key in variants}
        osdi_out = os.path.join(work, "osdi.txt")
        osdi_deck = description.ngspice_deck(osdi_out, "osdi", OSDI_LIBRARY)
        for _ in range(runs):
            ng_runs.append(run_ngspice(NGSPICE, deck, work, name))
            for key, (variant, workers, pins) in variants.items():
                core_runs[key].append(run_core(variant, core_text, work, name, workers, pins=pins))
            if "+osdi" in extras:
                osdi_runs.append(run_ngspice(NGSPICE_OSDI, osdi_deck, work, name + "_osdi"))
        ng_answers = ngspice_answers(description, ng_runs[-1], ng_out)
        if kind in ("tran", "dc"):
            for key in variants:
                refuse_still(name, ng_answers, core_runs[key][-1]["rows"])
        record["agreement"] = {key: compare(description, ng_answers, core_runs[key][-1]) for key in variants}
        if kind == "tran":
            # Agreement with ngspice finds bugs, in its own mode only; who is closer to the truth is `accuracy.py`'s to say.
            import accuracy
            import truth
            theirs = truth.Curve(ng_answers, accuracy.exact.corners(description))
            record["ngspice_mode"] = accuracy.ngspice_mode(name, description, work, theirs, description.watch, 1e3)
            for key in variants:
                record["agreement"][key]["agree"] = record["ngspice_mode"]["agree"]
        record["bitwise_one_two_workers"] = core_runs["core_1"][-1]["rows"] == core_runs["core_2"][-1]["rows"]
        record["ngspice"] = ngspice_summary(ng_runs, kind)
        if osdi_runs:
            record["ngspice_osdi"] = ngspice_summary(osdi_runs, kind)
            record["ngspice_osdi"]["aborted"] = "aborted" in osdi_runs[-1]["log"]
            record["ngspice_osdi"]["messages"] = [line.strip() for line in osdi_runs[-1]["log"].splitlines()
                                                  if any(w in line for w in ("Timestep too small", "aborted", "gmin", "source stepping"))]
            record["agreement"]["ngspice_osdi"] = compare_ngspice(description, ng_answers,
                                                                  ngspice_answers(description, osdi_runs[-1], osdi_out))
        for key in variants:
            record[key] = core_summary(core_runs[key])
        if kind == "tran":
            record["counts_beyond_ngspice"] = compare_counts(name, record["ngspice"], record["core_1"])
        # The instrumented build is another machine's: without it the record has no split of BSIM4's load.
        record["ngspice_bsim4"] = bsim4_instr(run_ngspice(NGSPICE_INSTR, deck, work, name + "_instr")["log"]) if os.path.exists(NGSPICE_INSTR) else {}
        record["profile"] = profile("release_probe", description, work, name)
        if kind == "op" or name == "dc_sweep_64":
            record["profile_continuation"] = profile("release_probe", description, work, name,
                                                     ("initialiser=continuation",))
        record["load_after"] = load()
    return record


def ngspice_summary(ng_runs, kind):
    parse = [ngspice_seconds(r)[0] for r in ng_runs]
    analysis = [ngspice_seconds(r)[1] for r in ng_runs]
    usage = ng_runs[-1]["rusage"]
    return {
        "parse_s": median_spread(parse), "analysis_s": median_spread(analysis),
        "total_s": median_spread([p + a for p, a in zip(parse, analysis)]),
        "process_wall_s": median_spread([r["wall"] for r in ng_runs]),
        "tran_s": median_spread([r["rusage"].get("Transient analysis time", 0.0) for r in ng_runs]),
        "ac_analysis_s": median_spread([r["rusage"].get("AC analysis time", 0.0) for r in ng_runs]),
        "iterations": usage.get("Total iterations"), "transient_iterations": usage.get("Transient iterations"),
        "accepted": usage.get("Accepted timepoints"), "rejected": usage.get("Rejected timepoints"),
        "timepoints": usage.get("Transient timepoints"), "equations": usage.get("Circuit Equations"),
        "load_s": usage.get("Transient load time") if kind == "tran" else usage.get("Matrix load time"),
        "factor_s": usage.get("Transient factor time") if kind == "tran" else usage.get("Matrix factor time"),
        "solve_s": usage.get("Transient solve time") if kind == "tran" else usage.get("Matrix solve time"),
        "reorder_s": usage.get("Matrix reorder time"), "trunc_s": usage.get("Transient trunc time"),
        "ac_s": usage.get("AC analysis time"), "ac_load_s": usage.get("AC load time"),
        "ac_factor_s": usage.get("AC factor time"), "ac_solve_s": usage.get("AC solve time"),
        "nonzeros": usage.get("Circuit total non-zeroes"),
        "solver": "KLU" if "Using KLU" in ng_runs[-1]["log"] else "Sparse 1.3",
        "ladder": rung(ng_runs[-1]["log"]),
        # Per device type, the load time a binary built from the instrumented tree reports (the OSDI build is one).
        "device_loads": [{"mode": m.group(1), "device": m.group(2), "loads": int(m.group(3)), "seconds": float(m.group(4))}
                         for m in re.finditer(r"ORACLE dev mode=(\w+) name=(\w+) calls=(\d+) sec=([0-9.]+)", ng_runs[-1]["log"])],
    }


def compare_ngspice(description, builtin, osdi):
    """The OSDI run's answers against the built-in model's, in the same shape as `compare`."""
    kind = description.analysis[0]
    if kind == "op":
        worst = max(abs(osdi[k] - v) for k, v in builtin.items())
        return {"max_volts": worst}
    if len(builtin) != len(osdi):
        return {"points_builtin": len(builtin), "points_osdi": len(osdi)}
    worst = max(abs(a - b) for x, y in zip(builtin, osdi) for a, b in zip(x[1:], y[1:]))
    return {"points": len(builtin), "max_difference": worst}


def machine():
    cpu = next((line.split(":", 1)[1].strip() for line in open("/proc/cpuinfo") if line.startswith("model name")), "?")
    return {"cpu": cpu, "vcpus": os.cpu_count(), "memory_kb": int(open("/proc/meminfo").readline().split()[1])}


def rung(log):
    lower = log.lower()
    if "source stepping" in lower:
        return "source stepping"
    return "gmin stepping" if "gmin stepping" in lower else "plain Newton"


def main():
    arguments = sys.argv[1:]
    if not arguments:
        sys.stderr.write(__doc__)
        return 2
    if arguments == ["check"]:
        check()
        return 0
    if arguments == ["list"]:
        print("\n".join(CASES))
        return 0
    runs, logs = 7, LOGS
    names, extras = [], set()
    for argument in arguments:
        if argument.startswith("runs="):
            runs = int(argument[5:])
        elif argument.startswith("logs="):
            logs = os.path.join(HERE, argument[5:])
        elif argument in ("+development", "+osdi") or argument.startswith("+pin:"):
            extras.add(argument)
        elif argument in CASES:
            names.append(argument)
        else:
            raise SystemExit(f"no case '{argument}'; the cases: {' '.join(CASES)}")
    os.makedirs(logs, exist_ok=True)
    for name in names:
        record = measure(name, runs, extras)
        with open(os.path.join(logs, f"{name}.json"), "w") as handle:
            json.dump(record, handle, indent=1)
        summary(record)
    return 0


def summary(record):
    ng = record["ngspice"]
    print(f"{record['case']}: {record['size']} load {record['load_before']} -> {record['load_after']}")
    print(f"  ngspice, one thread, analysis {ng['analysis_s']['median'] * 1e3:.3f} ms [{ng['analysis_s']['min'] * 1e3:.3f}, "
          f"{ng['analysis_s']['max'] * 1e3:.3f}] parse {ng['parse_s']['median'] * 1e3:.3f} process "
          f"{ng['process_wall_s']['median'] * 1e3:.1f}; iterations {ng['iterations']} (tran {ng['transient_iterations']}) "
          f"accepted {ng['accepted']} rejected {ng['rejected']} {ng['ladder']}")
    for key in ("ngspice_osdi",):
        if key in record:
            o = record[key]
            print(f"  {key} analysis {o['analysis_s']['median'] * 1e3:.3f} ms iterations {o['iterations']} "
                  f"accepted {o['accepted']} rejected {o['rejected']} aborted {o['aborted']} {o['messages']}")
    for key in [k for k in record if k.startswith("core_")]:
        core = record[key]
        ratio = ng["analysis_s"]["median"] / core["build_run_s"]["median"]
        print(f"  {key} build+run {core['build_run_s']['median'] * 1e3:.3f} ms [{core['build_run_s']['min'] * 1e3:.3f}, "
              f"{core['build_run_s']['max'] * 1e3:.3f}] (build {core['build_s']['median'] * 1e3:.3f}) ratio {ratio:.2f}; "
              f"iterations {core['iterations']} steps {core['steps']} {core['continuation']}")
    print(f"  agreement {record['agreement']}; one and two workers bitwise {record['bitwise_one_two_workers']}")
    if "counts_beyond_ngspice" in record:
        print(f"  steps beyond ngspice's {record['counts_beyond_ngspice']}")
    print(f"  bsim4 {record['ngspice_bsim4']}")
    paths = ", ".join(f"{e['path']}: {e['instances']} {e['kind']}" for e in record["core_1"]["evaluations"])
    print("  evaluated by " + (paths or "UNKNOWN PATH: this driver does not say; rebuild it (build.sh)"))
    slow = slow_path(record["core_1"])
    if slow:
        print(f"  SLOW PATH: {slow} transistors by VerA's own evaluation, not by a straight-line kernel; "
              "a card of another shape (docs/DECISIONS.md VK2) or a model without kernels (VK7)")


def slow_path(core):
    """The instances a run left to VerA's own evaluation, several times slower than a kernel."""
    return sum(e["instances"] for e in core["evaluations"] if e["path"] == "vera")


if __name__ == "__main__":
    sys.exit(main())
