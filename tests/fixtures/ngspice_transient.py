#!/usr/bin/env python3
"""Generates tests/fixtures/ngspice_transient.zon: ngspice 47's transients
of fourteen decks, each a fixture with its own tolerance (brief decision 6.12).

Usage:
    python3 -I tests/fixtures/ngspice_transient.py <ngspice> > tests/fixtures/ngspice_transient.zon

The decks, written below and typed once more in tests/ngspice_transient.zig:

1. `rc_pulse`: a 1 V pulse train (delay 1 ns, edges 0.1 ns, width 4.9 ns,
   period 10 ns) into 1 kohm and 1 pF, to 40 ns.
2. `rectifier`: a 2 V, 1 GHz sine through an npn with its collector tied
   to its base (Gummel-Poon at is = 1e-14, bf = 100, br = 2 and every
   other parameter at its default, which is the hand-written EM1) into
   1 pF in parallel with 1 kohm, to 5 ns, at 300 K.
3. `inverter_chain`: five resistor-load nMOS inverters from 1.8 V (20 kohm,
   MOS level 1 at kp = 1e-3, vto = 0.5, lambda = 0.05, gamma = 0, is = 0
   and w = l, which is the hand-written SQL), 10 fF on every output, driven
   by a 1.8 V pulse train (delay 0.1 ns, edges 50 ps, width 1.9 ns,
   period 4 ns), to 8 ns.
4. `bsim4_chain`: five CMOS inverters of ngspice's own BSIM4 (level 54) on
   the round-4 deck's cards (`tests/cards/bsim4_nch.zon`, `bsim4_pch.zon`,
   their `.model` lines unchanged; 0.4 um and 0.8 um by 0.1 um with their
   junction areas), from 1.2 V, driven by a 1.2 V pulse train (delay
   0.1 ns, edges 50 ps, width 0.45 ns, period 1 ns), to 2 ns, at ngspice's
   default temperature. The core runs the same source ported to Verilog-A
   (`models/bsim4va.va`) through VerA, so the oracle is independent of it.

5. `rc_given`: deck 1 to 4 ns from given values, 0 V in and 0.5 V out (`uic`,
   no operating point), where ngspice sets a breakpoint at the first print
   step. Its first row is then the first step's and not time zero.

6. `sky130_chain`: five inverters of SkyWater's own 1.8 V transistors (`models/cards/sky130_nfet_01v8.zon`,
   `sky130_pfet_01v8.zon`: their `.model` lines as the kit resolves them, but at `version = 4.8.2`, the model the
   core runs, where the kit asks for ngspice's older one), 1 um and 2 um by 0.15 um with their junction areas and no
   squares of diffusion, 2 fF at every output, from 1.8 V, driven by a 1.8 V pulse train with deck 4's times, to
   2 ns. Their body network keeps three nodes inside every transistor.

7. `sky130_drawn`: deck 6 as a layout has it, 0.29 um of diffusion at either end of a gate: 0.29 and 0.145 squares
   of one ohm, and the junctions that go with it. Five nodes inside every transistor.

8. `rc_held`: deck 1 to 4 ns from an operating point that holds the output at 1 V (`.ic` without `uic`) and lets it go.

9. `sky130_cells`: two memory cells of deck 7's inverters, a pass transistor of 1 um from the 1.8 V supply, its gate at
   0 V, at each of their nodes, 1 fF there; one is held at 1.2 and 0.6 V and the other the other way round, and let go, to 1 ns.

10. `line_matched`, `line_open`, `line_shorted`: one 1 V pulse (delay 1 ns, edges 0.1 ns, width 4 ns) through 50, 10
   and 10 ohms into a line without loss of 50 ohms and 1.3 ns, with 50 ohms, nothing and a source of 0 V at its end, to 15 ns. (Of a train ngspice knows the next edge or not by the rounding of its period.)

11. `line_ring`: the same pulse through 1 kohm into a ring of two such lines of 0.7 and 1.1 ns, 50 and 75 ohms. All with `rel=0.9`:
   the default of 1 takes no corner from an edge after rest (docs/DECISIONS.md T17). The ring with `abs=1e6`, volts a second: with 1 the last
   bit of a wave beside a corner, where a step is 1e-16 s, is a corner too, and by its rounding each program has its own.

12. `mesfet_gate`: a MESFET of level 1 whose gate hangs behind 1 pF on a 3 V pulse train and is held at -1 V by 10 kohm, its drain
   at 2 V behind 200 ohm with 50 fF, to 6 ns: what the gate gives back of what it took moves its bias from period to period.

Each deck runs twice. With the step capped at 2 ps (the round-4 decks'
cap) the script keeps every accepted point at least `SPACING` after the
last one kept; the test interpolates the core's own capped run linearly
at those times. At ngspice's default step control (tmax = min(tstep,
tstop / 50)) the script keeps every accepted point and ngspice's counts of
rejected points and transient Newton iterations; the core's port of the
same rules must take the same points, reject as often and iterate about
as much. Each deck carries its two tolerances in volts and their reason.

A run may also publish the point after Newton's last update in place of
ngspice's (docs/DECISIONS.md SC7), which ngspice's points then call wrong.
Two decks carry what such a run is held to at the default step control:
ngspice's own steps with Newton solved `SOLVED` times tighter, within
`updated` volts; and the truth and its slope at each of those points (two
refined runs extrapolated to a step of zero), with how far ngspice's default
run is from it.

The RC deck has a closed form (a sum of ramp responses): the script fails
unless both of ngspice's runs are within `CLOSED_FORM_BOUND` of it, and
records how far they are. The tolerances are about ten times what the
core measured against ngspice when they were set (2026-12-20): they check
that the core follows ngspice's rules, which on the linear deck leaves
only rounding, and on the others what the models and Newton's stopping
point differ in. They are not accuracy bounds: ngspice at its defaults is
not a 1e-6 oracle.
"""
import math
import os
import re
import subprocess
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "research", "vs-ngspice"))  # `-I` leaves every folder out
import truth  # noqa: E402

CAP = 2e-12
# The steps' own solution: Newton this much tighter.
SOLVED = 1e4
# The truth's runs: Newton solved far below any default, the truncation test off, the cap alone the step.
FINE = ".options reltol=1e-9 vntol=1e-12 abstol=1e-15 chgtol=1e-20 trtol=1e9 itl4=200"
FINE_CAPS = (1e-12, 5e-13, 2.5e-13)
CARDS = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "cards")
HAND_WRITTEN_TEMPERATURE = ".options temp=26.85 tnom=26.85"
SPACING = 0.05e-9
CLOSED_FORM_BOUND = 1e-3

RC_PULSE = {
    "lines": ["v1 in 0 pulse(0 1 1n 0.1n 0.1n 4.9n 10n)", "r1 in out 1k", "c1 out 0 1p"],
    "tran": (0.1e-9, 40e-9),
    "nodes": ["out"],
    "capped": 1e-12,
    "default": 1e-12,
    "reason": "A linear deck under the same rules: the same 460 points (times within 1e-23 s) "
              "and values within rounding (4.0e-14 V capped, 1.0e-14 V at the default control). "
              "ngspice lies 1.9e-7 V (capped) and 4.9e-4 V (default) from the closed form.",
}
RC_GIVEN = RC_PULSE | {
    "given": {"in": 0.0, "out": 0.5},
    "unknowns": (0.0, 0.5, 0.0),
    "tran": (0.1e-9, 4e-9),
    "reason": "A linear deck under the same rules: the same points, the corner at the first print step "
              "among them, and values within rounding.",
}
RC_HELD = RC_PULSE | {
    "held": {"out": 1.0},
    "tran": (0.1e-9, 4e-9),
    "reason": "A linear deck under the same rules: the same 66 points, and values within 1.0e-13 V, for 1e10 siemens hold a volt no better.",
}
RECTIFIER = {
    "lines": ["v1 in 0 sin(0 2 1g)", "q1 in in out qn", "c1 out 0 1p", "r1 out 0 1k",
              ".model qn npn is=1e-14 bf=100 br=2"],
    "tran": (50e-12, 5e-9),
    "nodes": ["out"],
    "capped": 2e-6,
    "default": 2e-6,
    # Measured: 4.2e-6 V, of which 4.0e-6 V is the steps: the core's are 1.5 fs from ngspice's solved
    # ones, and a fully solved run on steps that much apart ends that much apart. On the same steps the
    # core is 1.9e-7 V from the solution; second order leaves at most d^2 / (2 Vt) = 6.2e-7 V after the
    # largest last update d, 1.8e-4 V. ngspice's published points are 1.4e-4 V off.
    "updated": 1e-5,
    "corners": (0.0, 5e-9),
    "reason": "The same 111 points, 5 rejections and 306 iterations; the values differ by what "
              "the models differ in (Gummel-Poon's gmin across each junction, the constants of kT/q): "
              "2.4e-7 V capped and 2.5e-7 V at the default control on a 1.3 V swing.",
}
INVERTER_CHAIN = {
    "lines": ["vdd vdd 0 1.8", "vin in 0 pulse(0 1.8 0.1n 50p 50p 1.9n 4n)",
              ".model nm nmos level=1 vto=0.5 kp=1e-3 lambda=0.05 gamma=0 is=0"],
    "tran": (20e-12, 8e-9),
    "nodes": ["o0", "o1", "o2", "o3", "o4"],
    "capped": 1e-4,
    "default": 4e-4,
    "reason": "The same 432 points and 2 rejections; Newton stops at another point inside its "
              "acceptance (ngspice 940 iterations, the core 938), so the values differ by 7.6e-6 V "
              "capped and 3.5e-5 V at the default control on a 1.8 V swing; MOS1's gmin through "
              "20 kohm adds 3.8e-8 V.",
}


def bsim4_card(name, folder=CARDS):
    """The `.model` line of `<folder>/<name>.zon`, renamed `name`."""
    with open(os.path.join(folder, name + ".zon")) as handle:
        line = re.search(r'\.line = "([^"]*)"', handle.read()).group(1)
    return re.sub(r"^\.model\s+\S+", f".model {name}", line, flags=re.I)


BSIM4_CHAIN = {
    "lines": ["vdd vdd 0 1.2", "vin in 0 pulse(0 1.2 0.1n 50p 50p 0.45n 1n)", bsim4_card("bsim4_nch"), bsim4_card("bsim4_pch")],
    "options": "",
    "tran": (10e-12, 2e-9),
    "nodes": [f"s{k}" for k in range(1, 6)],
    "capped": 3e-8,
    "default": 3e-8,
    # Measured: 2.6e-8 V where ngspice's points are off by 6.7e-4 V.
    "updated": 1e-7,
    "corners": (0.0, 0.1e-9, 0.15e-9, 0.6e-9, 0.65e-9, 1.1e-9, 1.15e-9, 1.6e-9, 1.65e-9, 2e-9),
    "reason": "The same 232 points (times within 2e-25 s), 0 rejections and 549 iterations as ngspice's "
              "own BSIM4; the values within 2.8e-9 V capped and at the default control on a 1.2 V swing, "
              "which is where Newton stops at ngspice's default tolerances: at a converged point its C "
              "BSIM4 and the Verilog-A port agree to 1.2e-15 V (DECISIONS M11).",
}
previous = "in"
for stage in range(1, 6):
    BSIM4_CHAIN["lines"] += [
        f"mp{stage} s{stage} {previous} vdd vdd bsim4_pch w=0.8u l=0.1u ad=0.2p as=0.2p pd=2.1u ps=2.1u",
        f"mn{stage} s{stage} {previous} 0 0 bsim4_nch w=0.4u l=0.1u ad=0.1p as=0.1p pd=1.3u ps=1.3u",
    ]
    previous = f"s{stage}"
SKY130_CHAIN = {
    "lines": ["vdd vdd 0 1.8", "vin in 0 pulse(0 1.8 0.1n 50p 50p 0.45n 1n)"]
    + [bsim4_card(name, os.path.join(CARDS, "..", "..", "models", "cards")).replace("version=4.5", "version=4.8.2")
       for name in ("sky130_nfet_01v8", "sky130_pfet_01v8")],
    "options": "",
    "tran": (10e-12, 2e-9),
    "nodes": [f"o{k}" for k in range(5)],
    "capped": 1e-12,
    "default": 1e-12,
    "reason": "The same 232 points (times within 3e-25 s), 0 rejections and 624 iterations as ngspice's own BSIM4; "
              "the values within 2.7e-14 V capped and at the default control on a 1.8 V swing. The kit's spelling matters: ngspice "
              "reads `ngate=1e+23` as a hair above 1e23 and makes it 1e17, which moves these nodes by 0.8 mV; `1.0e+23` it reads as written.",
}
SKY130_DRAWN = dict(SKY130_CHAIN, lines=list(SKY130_CHAIN["lines"]), capped=1e-10, default=1e-10,
                    reason="The same 232 points, 0 rejections and 620 iterations as ngspice's own BSIM4; the values within 1.8e-11 V, which is the "
                           "rounding of a volt across the ends' 3 and 7 siemens.")
previous = "in"
for stage in range(5):
    SKY130_DRAWN["lines"] += [
        f"mn{stage} o{stage} {previous} 0 0 sky130_nfet_01v8 w=1u l=0.15u ad=0.29p as=0.29p pd=2.58u ps=2.58u nrd=0.29 nrs=0.29",
        f"mp{stage} o{stage} {previous} vdd vdd sky130_pfet_01v8 w=2u l=0.15u ad=0.58p as=0.58p pd=4.58u ps=4.58u nrd=0.145 nrs=0.145",
        f"c{stage} o{stage} 0 2f",
    ]
    SKY130_CHAIN["lines"] += [
        f"mn{stage} o{stage} {previous} 0 0 sky130_nfet_01v8 w=1u l=0.15u ad=0.265p as=0.265p pd=2.53u ps=2.53u nrd=0 nrs=0",
        f"mp{stage} o{stage} {previous} vdd vdd sky130_pfet_01v8 w=2u l=0.15u ad=0.53p as=0.53p pd=4.53u ps=4.53u nrd=0 nrs=0",
        f"c{stage} o{stage} 0 2f",
    ]
    previous = f"o{stage}"
MESFET_GATE = {
    "lines": ["vg a 0 pulse(-3 0 0.5n 50p 50p 1n 3n)", "cc a g 1p", "rg g b 10k", "vb b 0 -1", "vdd vdd 0 2", "rd vdd d 200", "cd d 0 50f", "z1 d g 0 zn",
              ".model zn nmf vto=-1.5 beta=1e-2 alpha=2 lambda=0.05 cgs=3e-13 cgd=5e-14"],
    "tran": (10e-12, 6e-9),
    "nodes": ["g", "d"],
    "capped": 1e-3,
    "default": 2e-2,
    "reason": "Capped at 2 ps under 1 mV on a swing of 2 V. At the default control 648 points for ngspice's 637, for a node's whole charge bounds the step here "
              "and each junction's there: 11.7 mV apart, where ngspice is 17 mV (gate) and 56 mV (drain) from its own run at 0.1 ps. With the capacitances times "
              "their rates in place of the charge it was 54 mV capped and 256 mV.",
}
SKY130_CELLS = dict(SKY130_DRAWN, lines=SKY130_CHAIN["lines"][:1] + SKY130_CHAIN["lines"][2:4], tran=(10e-12, 1e-9), nodes=["q0", "b0", "q1", "b1"],
                    held={"q0": 1.2, "b0": 0.6, "q1": 0.6, "b1": 1.2}, capped=1e-10, default=1e-10,
                    reason="The same 108 points, 0 rejections and as many iterations as ngspice's own BSIM4; the values within 5.9e-12 V.")
for cell in range(2):
    for out, gate in ((f"q{cell}", f"b{cell}"), (f"b{cell}", f"q{cell}")):
        SKY130_CELLS["lines"] += [
            f"mn{out} {out} {gate} 0 0 sky130_nfet_01v8 w=1u l=0.15u ad=0.29p as=0.29p pd=2.58u ps=2.58u nrd=0.29 nrs=0.29",
            f"ma{out} vdd 0 {out} 0 sky130_nfet_01v8 w=1u l=0.15u ad=0.29p as=0.29p pd=2.58u ps=2.58u nrd=0.29 nrs=0.29",
            f"mp{out} {out} {gate} vdd vdd sky130_pfet_01v8 w=2u l=0.15u ad=0.58p as=0.58p pd=4.58u ps=4.58u nrd=0.145 nrs=0.145",
            f"c{out} {out} 0 1f",
        ]
PULSE = "v1 s 0 pulse(0 1 1n 0.1n 0.1n 4n 1)"
LINE = {"tran": (0.2e-9, 15e-9), "options": "", "capped": 1e-6, "default": 1e-6, "reason": "The same points, rejections and iterations but in the ring; values within 1.2e-15 V."}
LINES = {
    "line_matched": LINE | {"nodes": ["a", "b"], "lines": [PULSE, "r1 s a 50", "t1 a 0 b 0 z0=50 td=1.3n rel=0.9", "r2 b 0 50"]},
    "line_open": LINE | {"nodes": ["a", "b"], "lines": [PULSE, "r1 s a 10", "t1 a 0 b 0 z0=50 td=1.3n rel=0.9"]},
    "line_shorted": LINE | {"nodes": ["a", "b"], "lines": [PULSE, "r1 s a 10", "t1 a 0 b 0 z0=50 td=1.3n rel=0.9", "v2 b 0 0"]},
    "line_ring": LINE | {"nodes": ["a", "b"], "lines": [PULSE, "r1 s a 1k", "t1 a 0 b 0 z0=50 td=0.7n rel=0.9 abs=1e6", "t2 b 0 a 0 z0=75 td=1.1n rel=0.9 abs=1e6"]},
}
STAGES = 5
previous = "in"
for stage in range(STAGES):
    INVERTER_CHAIN["lines"] += [f"r{stage} vdd o{stage} 20k", f"m{stage} o{stage} {previous} 0 0 nm w=1u l=1u",
                                f"c{stage} o{stage} 0 10f"]
    previous = f"o{stage}"


def run_ngspice(ngspice, deck, tmax):
    """Runs `deck` and returns its accepted times, per node its values, and
    its counts of rejected points and Newton iterations."""
    step, stop = deck["tran"]
    cap = f" 0 {tmax!r}" if tmax is not None else ""
    with tempfile.TemporaryDirectory() as work:
        path = os.path.join(work, "deck.cir")
        out = os.path.join(work, "out.txt")
        vectors = " ".join(f"v({name})" for name in deck["nodes"])
        given = " ".join(f"v({name})={value!r}" for name, value in deck.get("given", deck.get("held", {})).items())
        body = deck["lines"] + ([f".ic {given}"] if given else []) + [
            deck.get("options", HAND_WRITTEN_TEMPERATURE),
            ".control", "set wr_singlescale", "set wr_vecnames", "option numdgt=17",
            f"tran {step!r} {stop!r}{cap}{' uic' if 'given' in deck else ''}", f"wrdata {out} {vectors}", "rusage traniter rejected",
            "quit", ".endc", ".end",
        ]
        with open(path, "w") as handle:
            handle.write("* generated by tests/fixtures/ngspice_transient.py\n" + "\n".join(body) + "\n")
        log = subprocess.run([ngspice, "-b", path], check=True, capture_output=True, text=True).stdout
        with open(out) as handle:
            rows = [line.split() for line in handle.read().splitlines() if line.strip()]
    header = rows[0]
    table = [[float(value) for value in row] for row in rows[1:]]
    times = [row[0] for row in table]
    values = [[row[header.index(f"v({name})")] for row in table] for name in deck["nodes"]]
    counts = {}
    for line in log.splitlines():
        for key, label in (("rejected", "Rejected timepoints"), ("iterations", "Transient iterations")):
            if line.startswith(label):
                counts[key] = int(line.split("=")[1])
    return times, values, counts


def interpolate(times, values, at):
    """The piecewise-linear interpolant of (times, values) at `at`."""
    low, high = 0, len(times) - 1
    while high - low > 1:
        middle = (low + high) // 2
        if times[middle] <= at:
            low = middle
        else:
            high = middle
    span = times[high] - times[low]
    theta = 0.0 if span == 0 else (at - times[low]) / span
    return values[low] + theta * (values[high] - values[low])


def thin(times):
    """Indices of the accepted points kept as samples: the first, then each
    first point at least `SPACING` after the last kept, and the last."""
    kept = [0]
    for index, at in enumerate(times):
        if at - times[kept[-1]] >= SPACING:
            kept.append(index)
    if kept[-1] != len(times) - 1:
        kept.append(len(times) - 1)
    return kept


def pulse_closed_form(t):
    """The RC deck's output: per period, the responses to four ramps."""
    tau = 1e3 * 1e-12
    delay, rise, fall, width, period = 1e-9, 0.1e-9, 0.1e-9, 4.9e-9, 10e-9

    def ramp(since, slope):
        if since <= 0:
            return 0.0
        return slope * (since - tau * (1 - math.exp(-since / tau)))

    total = 0.0
    for cycle in range(5):
        start = delay + cycle * period
        total += ramp(t - start, 1 / rise) - ramp(t - start - rise, 1 / rise)
        total -= ramp(t - start - rise - width, 1 / fall) - ramp(t - start - rise - width - fall, 1 / fall)
    return total


def measure(ngspice, deck):
    times, values, _ = run_ngspice(ngspice, deck, CAP)
    kept = thin(times)
    default_times, default_values, counts = run_ngspice(ngspice, deck, None)
    return {"samples": [times[index] for index in kept],
            "reference": [[node[index] for index in kept] for node in values],
            "default_times": default_times, "default_values": default_values, "counts": counts}


def solved(deck):
    """`deck` with Newton `SOLVED` times tighter: `trtol` as much larger, so that
    the truncation test keeps its product and the run its steps."""
    tight = f".options reltol={1e-3 / SOLVED!r} abstol={1e-12 / SOLVED!r} vntol={1e-6 / SOLVED!r} trtol={7 * SOLVED!r} itl4=200"
    return deck | {"options": deck.get("options", HAND_WRITTEN_TEMPERATURE) + "\n" + tight}


def truth_of(deck):
    """The deck's answer at a step of zero, as `research/vs-ngspice/truth.py` makes
    it: two runs of ngspice at small capped steps, Newton solved, extrapolated."""
    fine = deck | {"options": deck.get("options", HAND_WRITTEN_TEMPERATURE) + "\n" + FINE}
    runs = []
    for cap in FINE_CAPS:
        times, values, _ = run_ngspice(deck["ngspice"], fine, cap)
        runs.append(truth.Curve(np.column_stack([times, np.transpose(values)]), deck["corners"]))
    answers = [truth.extrapolated(coarse, finer) for coarse, finer in zip(runs, runs[1:])]
    return answers[-1], truth.distance(answers[-1], answers[-2])[0]


def measure_updated(ngspice, deck, measured):
    """What a run that publishes the updated point is held to: ngspice's own steps
    solved fully, the truth and its slopes there, and ngspice's distance from it."""
    times, values, counts = run_ngspice(ngspice, solved(deck), None)
    if len(times) != len(measured["default_times"]) or counts["rejected"] != measured["counts"]["rejected"]:
        raise SystemExit("the solved run takes other steps")
    exactly, sure = truth_of(deck | {"ngspice": ngspice})
    own = np.abs(np.transpose(measured["default_values"]) - exactly.at(measured["default_times"])).max()
    if sure > 0.01 * own:
        raise SystemExit(f"the truth is sure to {sure} V where ngspice errs by {own} V")
    return {"times": times, "values": values, "truth": exactly.at(times).T.tolist(), "slopes": exactly.at(times, slope=True).T.tolist(),
            "ngspice_error": float(own), "solved_error": float(np.abs(np.transpose(values) - exactly.at(times)).max())}


def closed_form_deviation(times, values):
    return max(abs(value - pulse_closed_form(at)) for at, value in zip(times, values))


def write_run(out, name, times, values):
    out.append(f"        .{name} = .{{")
    out.append("            .times = .{")
    out += chunks(times, "                ")
    out.append("            },")
    write_rows(out, "values", values, "            ")
    out.append("        },")


def write_rows(out, name, rows, indent):
    out.append(f"{indent}.{name} = .{{")
    for row in rows:
        out.append(indent + "    .{")
        out += chunks(row, indent + "        ")
        out.append(indent + "    },")
    out.append(indent + "},")


def write_deck(out, name, deck, measured, extra):
    out.append(f"    .{name} = .{{")
    out.append(f"        .capped_volts = {deck['capped']!r},")
    out.append(f"        .default_volts = {deck['default']!r},")
    out.append(f"        .reason = \"{deck['reason']}\",")
    out.append(f"        .print_step = {deck['tran'][0]!r},")
    out.append(f"        .end = {deck['tran'][1]!r},")
    out.append(f"        .default_rejected = {measured['counts']['rejected']},")
    out.append(f"        .default_iterations = {measured['counts']['iterations']},")
    out += [f"        {line}" for line in extra]
    write_run(out, "capped", measured["samples"], measured["reference"])
    write_run(out, "default", measured["default_times"], measured["default_values"])
    if "updated" in deck:
        updated = measured["updated"]
        sys.stderr.write(f"{name}: ngspice errs by {updated['ngspice_error']:.6e} V, its solved steps by {updated['solved_error']:.6e} V\n")
        out.append("        .updated = .{")
        out.append(f"            .solved_volts = {deck['updated']!r},")
        out.append(f"            .ngspice_error_volts = {updated['ngspice_error']!r},")
        write_run(out, "solved", updated["times"], updated["values"])
        write_rows(out, "truth", updated["truth"], "            ")
        write_rows(out, "slopes", updated["slopes"], "            ")
        out.append("        },")
    out.append("    },")


def chunks(numbers, indent):
    return [indent + " ".join(f"{value!r}," for value in numbers[start:start + 4])
            for start in range(0, len(numbers), 4)]


def main():
    if len(sys.argv) != 2:
        sys.stderr.write(__doc__)
        return 2
    ngspice = sys.argv[1]
    version = subprocess.run([ngspice, "-v"], check=True, capture_output=True, text=True).stdout
    version = next(line for line in version.splitlines() if "ngspice-" in line).strip(" *").split()[0]

    out = ["// Generated by tests/fixtures/ngspice_transient.py from " + version + ".",
           "// Do not edit: rerun the generator. Times in seconds, values in volts.",
           ".{",
           f"    .version = \"{version}\",",
           f"    .cap = {CAP!r},"]
    rc = measure(ngspice, RC_PULSE)
    capped = closed_form_deviation(rc["samples"], rc["reference"][0])
    default = closed_form_deviation(rc["default_times"], rc["default_values"][0])
    for label, deviation in (("capped", capped), ("default", default)):
        if deviation > CLOSED_FORM_BOUND:
            raise SystemExit(f"rc_pulse: ngspice's {label} run lies {deviation!r} V from the closed form")
    write_deck(out, "rc_pulse", RC_PULSE, rc, [
        f".closed_form_capped_volts = {capped!r},", f".closed_form_default_volts = {default!r},"])
    write_deck(out, "rc_given", RC_GIVEN, measure(ngspice, RC_GIVEN), [".given = .{ " + ", ".join(map(repr, RC_GIVEN["unknowns"])) + " },"])
    held = lambda deck: [".held = .{ " + ", ".join(f'.{{ "v({name})", {value!r} }}' for name, value in deck["held"].items()) + " },"]  # noqa: E731
    write_deck(out, "rc_held", RC_HELD, measure(ngspice, RC_HELD), held(RC_HELD))
    write_deck(out, "sky130_cells", SKY130_CELLS, measure(ngspice, SKY130_CELLS), held(SKY130_CELLS))
    for name, deck in LINES.items():
        write_deck(out, name, deck, measure(ngspice, deck), [])
    for name, deck in (("rectifier", RECTIFIER), ("inverter_chain", INVERTER_CHAIN), ("bsim4_chain", BSIM4_CHAIN), ("sky130_chain", SKY130_CHAIN), ("sky130_drawn", SKY130_DRAWN), ("mesfet_gate", MESFET_GATE)):
        measured = measure(ngspice, deck)
        if "updated" in deck:
            measured["updated"] = measure_updated(ngspice, deck, measured)
        write_deck(out, name, deck, measured, [])
    out.append("}")
    sys.stdout.write("\n".join(out) + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
