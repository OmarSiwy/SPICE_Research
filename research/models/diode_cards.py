#!/usr/bin/env python3
"""Random diode cards, ours against ngspice: the current at rest and at 1 MHz at 15 biases a card.

Usage: python3 -I research/models/diode_cards.py <circuit-spice> <ngspice 47> <ngspice's head> <cards> <seed>

Every parameter of the element is there with a chance of 0.1, 0.3 or 0.6 a card. One version of ngspice judges a card: its head
(5314f238) where recombination is given, which release 47 holds at -3 vte in reverse; release 47 for the rest, whose breakdown
current the head scales with the area. No card has both, and none has `m` at level 3 with `w` and `l`, which 47 counts twice.
Over 10 A, and under what gmin and 9 V across a few milliohm leave uncertain, nothing is compared. Prints each card that is off
by more than 2e-4 and ends with their number; decks of 25 cards, for a process start costs more than they do.
"""
import os
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

APART = 2e-4


def power(low, high):
    return lambda dice: 10 ** dice.uniform(low, high)


def between(low, high):
    return lambda dice: dice.uniform(low, high)


def one(*values):
    return lambda dice: dice.choice(values)


MODEL = {
    "n": between(0.9, 2), "rs": power(-6, 2), "ikf": power(-8, -2), "ikr": power(-12, -4), "ikp": power(-8, -2), "isr": power(-13, -9), "nr": between(1.5, 2.5),
    "bv": between(4, 11), "ibv": power(-6, -3), "nbv": between(1, 2), "cjo": power(-14, -11), "vj": between(0.5, 1), "m": between(0.3, 0.6), "fc": between(0.3, 0.7),
    "tt": power(-10, -7), "jsw": power(-15, -10), "ns": between(0.9, 1.5), "cjp": power(-14, -11), "php": between(0.5, 1), "mjsw": between(0.2, 0.5), "fcs": between(0.3, 0.7),
    "jtun": power(-16, -12), "jtunsw": power(-16, -12), "ntun": between(15, 40), "xtitun": between(1, 4), "keg": between(0.5, 1.5), "tnom": between(15, 60), "tlev": one(0, 1, 2),
    "tlevc": one(0, 1), "eg": between(0.7, 1.2), "gap1": power(-4, -3), "gap2": between(200, 1200), "xti": between(1, 4), "tcv": power(-5, -3), "tm1": power(-5, -4),
    "tm2": power(-8, -7), "cta": power(-4, -3), "tpb": power(-4, -3), "ctp": power(-4, -3), "tphp": power(-4, -3), "trs": power(-4, -3), "trs2": power(-7, -6),
    "level": one(1, 3), "lm": power(-6, -5), "wm": power(-6, -5), "xm": power(-8, -7), "xom": power(3, 4), "lp": power(-6, -5), "wp": power(-6, -5), "xp": power(-8, -7),
    "xoi": power(3, 4), "xw": power(-8, -7),
}
INSTANCE = {"area": power(-1, 1), "pj": power(-1, 1), "temp": between(-40, 120), "dtemp": between(-20, 40), "w": power(-1, 1), "l": power(-1, 1), "m": one(2, 3)}
BIASES = (-12, -9, -6, -3, -1, -0.4, -0.15, -0.08, -0.05, 0.1, 0.3, 0.45, 0.6, 0.7, 0.8)
SMALL_SIGNAL = "ac lin 1 1e6 1e6"


def card(seed, number):
    """The model's values and the instance's of card `number`."""
    dice = random.Random(seed * 100000 + number)
    chance = dice.choice((0.1, 0.3, 0.6))
    model, instance = ({name: draw(dice) for name, draw in table.items() if dice.random() < chance} for table in (MODEL, INSTANCE))
    model["is"] = 10 ** dice.uniform(-15, -9)
    if "bv" in model:
        model.pop("isr", None)
    if model.get("level") == 3 and {"w", "l"} <= set(instance):
        instance.pop("m", None)
    return model, instance


def deck(cards, tail):
    """One diode a card and bias, each on a source of its own."""
    spelled = lambda values: " ".join(f"{name}={value:.6g}" for name, value in values.items())
    lines = ["* random diodes"]
    for number, (model, instance) in cards.items():
        lines.append(f".model m{number} d({spelled(model)})")
        for at, volts in enumerate(BIASES):
            lines += [f"v{number}_{at} a{number}_{at} 0 dc {volts} ac 1", f"d{number}_{at} a{number}_{at} 0 m{number} {spelled(instance)}"]
    return "\n".join([*lines, ".options reltol=1e-7 abstol=1e-17 vntol=1e-10 gmin=1e-15", *tail, ".end", ""])


def ngspice(program, folder, cards):
    """Per card its currents at rest and at 1 MHz; None where it did not converge, one card for all."""
    wrote = lambda kind, number: os.path.join(folder, f"{kind}{number}")
    save = lambda kind: [f"wrdata {wrote(kind, number)} " + " ".join(f"i(v{number}_{at})" for at in range(len(BIASES))) for number in cards]
    path = os.path.join(folder, "theirs.cir")
    with open(path, "w") as file:
        file.write(deck(cards, [".control", "option numdgt=12", "set wr_singlescale", "op", *save("rest"), SMALL_SIGNAL, *save("small"), "quit", ".endc"]))
    subprocess.run([program, "-b", path], capture_output=True, timeout=300)
    if not all(os.path.exists(wrote("small", number)) for number in cards):
        return None
    out = {}
    for number in cards:
        rest, small = ([float(word) for word in open(wrote(kind, number)).read().split()][1:] for kind in ("rest", "small"))
        out[number] = rest, [complex(*small[2 * at:2 * at + 2]) for at in range(len(BIASES))]
    return out


def ours(program, folder, cards):
    """The same of the core."""
    read = []
    for kind in ("op", SMALL_SIGNAL):
        path, answers = os.path.join(folder, "ours.cir"), os.path.join(folder, kind.split()[0] + ".csv")
        with open(path, "w") as file:
            file.write(deck(cards, ["." + kind]))
        told = subprocess.run([program, path, "out=" + answers], capture_output=True, text=True, timeout=300)
        assert os.path.exists(answers), told.stderr
        names, row = [line.strip().split(",") for line in open(answers)][:2]
        read.append(dict(zip(names, map(float, row))))
    places = range(len(BIASES))
    return {number: ([read[0][f"i(v{number}_{at})"] for at in places], [complex(read[1][f"i(v{number}_{at})_re"], read[1][f"i(v{number}_{at})_im"]) for at in places]) for number in cards}


def apart(theirs, mine, floor):
    return 0 if abs(theirs) > 10 or abs(mine) > 10 or abs(theirs - mine) <= floor else abs(theirs - mine) / max(abs(theirs), abs(mine))


def compare(programs, seed, numbers):
    cards = {number: card(seed, number) for number in numbers}
    with tempfile.TemporaryDirectory() as folder:
        mine = ours(programs[0], folder, cards)
        release, head = (ngspice(program, folder, cards) for program in programs[1:])
    if not release or not head:
        return None
    off = []
    for number, (model, instance) in cards.items():
        rest, small = (head if "isr" in model else release)[number]
        fine = 1e-15 * max(map(abs, BIASES)) / model.get("rs", 1) * instance.get("area", 1) * instance.get("m", 1)  # what a double resolves across the resistance
        worst = max((apart(a, b, 3e-15 + 1e-14 * abs(volts) + fine), "at rest", volts, a, b) for volts, a, b in zip(BIASES, rest, mine[number][0]))
        moved = max((apart(a, b, 3e-14 + fine) * (abs(still) < 10), "at 1 MHz", volts, str(a), str(b)) for volts, a, b, still in zip(BIASES, small, mine[number][1], rest))
        worst = max(worst, moved, key=lambda row: row[0])
        if worst[0] > APART:
            off.append((number, *worst, " ".join(sorted(model)), " ".join(sorted(instance))))
    return off


def main():
    if len(sys.argv) != 6:
        sys.stderr.write(__doc__)
        return 2
    programs, count, seed = sys.argv[1:4], int(sys.argv[4]), int(sys.argv[5])
    with ThreadPoolExecutor(8) as crew:
        parts = [range(first, min(first + 25, count)) for first in range(0, count, 25)]
        judged = list(crew.map(lambda numbers: compare(programs, seed, numbers), parts))
    off = [row for part in judged for row in part or ()]
    for number, much, where, volts, theirs, mine, model, instance in off:
        print(f"{number}: {much:.1e} {where}, {volts} V: ngspice {theirs}, ours {mine} | {model} | {instance}")
    print(f"{len(off)} of {count} cards off by more than {APART}, {sum(len(part) for part, row in zip(parts, judged) if row is None)} without an answer of ngspice's")
    return 0


if __name__ == "__main__":
    sys.exit(main())
