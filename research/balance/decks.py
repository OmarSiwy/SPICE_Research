#!/usr/bin/env python3
"""The circuits a periodic state is asked of here: a name, its kind, a netlist, the tone (an oscillator's node before it) and the harmonics asked.
Those of `research/periodic/kept.py`, whose truth is known, the suite's sized amplifier, and what neither has: an amplifier driven hard, a mixer of many
cells, a chain of logic under a clock, a buck converter, a ring of transistors, wires around few transistors, transistors all unlike."""
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "periodic"))
import judges  # noqa: E402
import kept  # noqa: E402

SIZED = os.environ.get("SIZED", "/home/omare/Documents/Projects/Ongoing/spice-work/conformance-bench/tests/netlist/sized")
NMOS = ".model n nmos level=54 version=4.8 toxe=1.8e-9 vth0=0.35 u0=0.03 k1=0.5\n"
PMOS = ".model p pmos level=54 version=4.8 toxe=1.8e-9 vth0=-0.35 u0=0.01 k1=0.5\n"
KIND = {"BSIM4 switch": "switched", "1 fF": "pumped", "1 pF": "pumped", "clocked pair": "switched", "ring mixer": "mixer", "switched cap": "switched",
        "rectifier": "rectifier", "linear": "linear", "limiter": "limiter", "Gilbert": "mixer", "LC osc": "oscillator"}


def sized(devices, volts="0.1", unlike=False):
    text = open(f"{SIZED}/hb_amplifier_{devices}.sp").read().replace("sin(0.5 0.1 100meg)", f"sin(0.5 {volts} 100meg)")
    return "\n".join(line for line in text.split("\n")[1:] if not line.startswith((".hb", ".end\n", "*")) and line != ".end") + "\n"


def flat(stages, volts, seed=0, wires=0):
    """`stages` common-source stages between two trees of resistors, a width of its own each where there is a `seed`; `wires` sections of wire before each."""
    dice, text = random.Random(seed), [NMOS, "vdd v 0 1.1", f"vin in 0 sin(0.5 {volts} 100meg)", "rout out 0 1meg"]
    for i in range(stages):
        width = f"{dice.uniform(1, 3):.4f}u" if seed else "2u"
        text.append(f"rg{i} in g{i}_0 1k")
        for k in range(wires):
            text += [f"rw{i}_{k} g{i}_{k} g{i}_{k + 1} 20", f"cw{i}_{k} g{i}_{k + 1} 0 0.5f"]
        text += [f"m{i} d{i} g{i}_{wires} 0 0 n w={width} l=0.1u", f"rl{i} v d{i} 5k", f"cl{i} d{i} 0 5f", f"ro{i} d{i} out 5k"]
    return "\n".join(text) + "\n"


def logic(stages, hertz):
    text = [NMOS, PMOS, "vdd v 0 1.1", f"vck i0 0 sin(0.55 0.55 {hertz})"]
    for i in range(stages):
        text += [f"mn{i} i{i + 1} i{i} 0 0 n w=1u l=0.1u", f"mp{i} i{i + 1} i{i} v v p w=2u l=0.1u", f"c{i} i{i + 1} 0 2f"]
    return "\n".join(text) + "\n"


def cells(count):
    """Gilbert cells in parallel on one supply and one clock."""
    cell = judges.cell(rf="0.7").split("\n")
    head, body = [line for line in cell if line.startswith((".model", "v"))], [line for line in cell if line and not line.startswith((".model", "v"))]
    text = head + [".subckt cell vdd s rn lp ln bias"] + body + [".ends"] + [f"x{i} vdd s rn lp ln bias cell" for i in range(count)]
    return "\n".join(text) + "\n"


BUCK = NMOS + ("vin in 0 1.8\nvg g 0 pulse(0 3 0 5n 5n 400n 1u)\nm1 in g sw 0 n w=2000u l=0.2u\nd1 0 sw d\n.model d d is=1e-9 rs=0.05 cjo=10p\n"
               "l1 sw out 2u\nc1 out 0 1u\nr1 out 0 5\n")


def every():
    for name, deck, tone, _, harmonics in kept.DECKS:
        kind = next((kind for part, kind in KIND.items() if name.startswith(part)), "corpus")
        for count in harmonics:
            yield f"{name}, {count}", kind, deck, tone, count
    for devices in (10, 1000):
        yield f"amplifier {devices}, 0.1 V", "amplifier", sized(devices), "100meg", 7
    for volts in ("0.01", "0.3", "0.5"):
        yield f"amplifier 1000, {volts} V", "amplifier", sized(1000, volts), "100meg", 7
    yield "amplifier of 200, unlike", "amplifier", flat(200, 0.1, 1), "100meg", 7
    yield "amplifier of 20, 40 wires each", "wires", flat(20, 0.1, 1, 40), "100meg", 7
    yield "Gilbert cells, 50", "mixer", cells(50), "100meg", 8
    yield "inverters, 6, at 1 GHz", "logic", logic(6, "1g"), "1g", 16
    yield "inverters, 40, at 1 GHz", "logic", logic(40, "1g"), "1g", 16
    yield "buck", "switched", BUCK, "1meg", 32
