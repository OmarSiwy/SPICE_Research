#!/usr/bin/env python3
"""Random cards of the old transistor levels, ours against ngspice: every terminal's current at rest and its capacitive part at 1 MHz.

Usage: python3 -I research/models/transistor_cards.py <circuit-spice> <ngspice 47> <mos1|mos2|mos3|mos6|mos9|jfet|jfet2|mes|mesa|hfet1|hfet2> <cards> <seed> [always=<name>,...]

Every parameter of the level and of its element is there with a chance of 0.1, 0.3 or 0.6 a card, those of `always` in each, and
one in ten of those that may be is given as 0, which is not the same as left out. A card stands at 36 biases, half of them with
drain and source exchanged, each transistor on sources of its own; every terminal's current is compared. Gate, drain and bulk are
driven together, so a capacitance that is off shows in one current or another. Conductances are not judged: ours are the slopes of the currents, ngspice's here and there a formula of its own. So 1 MHz counts where no resistance
in series mixes the two, not for level 6, which has no small signal in ngspice, and not for the second JFET's traps and heat with
the channel reversed, where `jfet2acld.c` hands on voltages of one end and slopes of the other. Prints each card that is off by
more than 2e-4, the parameters commoner among those than among all, and their number.
"""
import os
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

APART = 2e-4
SMALL_SIGNAL = "ac lin 1 1e6 1e6"


def power(low, high):
    return lambda dice: 10 ** dice.uniform(low, high)


def between(low, high):
    return lambda dice: dice.uniform(low, high)


def one(*values):
    return lambda dice: dice.choice(values)


JUNCTION = {"rd": power(0, 3), "rs": power(0, 3), "fc": between(0.3, 0.7), "is": power(-16, -12), "pb": between(0.6, 1), "tnom": between(15, 60)}
MOS = JUNCTION | {
    "vto": between(-0.5, 1.5), "gamma": between(0.1, 1.5), "phi": between(0.5, 0.9), "tox": power(-8, -7), "ld": power(-8, -7), "nsub": power(14.5, 17), "nss": power(9, 11),
    "tpg": one(-1, 0, 1), "rsh": power(0, 2), "js": power(-8, -3), "cbd": power(-15, -12), "cbs": power(-15, -12), "cj": power(-5, -3), "cjsw": power(-12, -9),
    "mj": between(0.3, 0.6), "mjsw": between(0.2, 0.5), "cgso": power(-12, -9), "cgdo": power(-12, -9), "cgbo": power(-12, -9), "u0": between(200, 900),
}
SHORT = {"delta": between(0.1, 3), "xj": power(-7, -6), "nfs": power(9, 12), "vmax": power(4, 6)}
THIRD = MOS | SHORT | {
    "kp": power(-6, -4), "eta": power(-2, 0), "theta": power(-2, -0.5), "kappa": power(-2, 0.3), "delvto": between(-0.3, 0.3), "xl": between(-1e-7, 1e-7),
    "wd": power(-8, -7), "xw": between(-1e-7, 1e-7),
}
HETERO = {
    "rd": power(0, 2), "rs": power(0, 2), "rdi": power(0, 2), "rsi": power(0, 2), "lambda": between(0.01, 0.2), "mu": between(0.02, 0.5), "vs": between(0.7e5, 2e5), "eta": between(1.1, 2), "m": between(1, 4),
    "mc": between(2, 4), "sigma0": between(0.02, 0.15), "vsigmat": between(0.2, 1.2), "vsigma": between(0.05, 0.3), "nmax": power(16, 16.7), "gamma": between(2, 4), "epsi": between(1e-10, 1.2e-10), "del": between(0.02, 0.06),
}
LAYERS = {
    "vto": between(-0.5, 0.5), "di": power(-7.7, -7.1), "deltad": power(-8.7, -8), "delta": between(2, 5), "p": between(0.8, 1.2), "eta1": between(1.5, 2.5), "eta2": between(1.5, 2.5), "d1": power(-7.8, -7.2),
    "d2": power(-7, -6.5), "vt1": between(0.2, 1), "vt2": between(-0.5, 0.5), "kvto": power(-4, -3), "kmu": power(-4, -3), "klambda": power(-4, -3),
}
MODELS = {
    "mos1": ("nmos", "pmos", 1, MOS | {"kp": power(-6, -4), "lambda": power(-3, -1)}),
    "mos2": ("nmos", "pmos", 2, MOS | SHORT | {"kp": power(-6, -4), "lambda": power(-3, -1), "uexp": between(0.05, 0.5), "ucrit": power(3, 5), "neff": between(0.5, 10)}),
    "mos3": ("nmos", "pmos", 3, THIRD),
    "mos6": ("nmos", "pmos", 6, MOS | {
        "kv": between(1, 4), "nv": between(0.4, 1), "kc": power(-6, -4), "nc": between(0.5, 1.5), "gamma1": power(-3, -1), "sigma": power(-3, -1), "lambda": power(-3, -1),
        "lambda0": power(-3, -1), "lambda1": power(-3, -1),
    }),
    "mos9": ("nmos", "pmos", 9, THIRD),
    "jfet": ("njf", "pjf", 1, JUNCTION | {
        "vto": between(-3, -0.3), "beta": power(-5, -2), "lambda": power(-3, -1), "b": between(0.3, 1.5), "n": between(1, 2), "cgs": power(-14, -11), "cgd": power(-14, -11),
        "tcv": power(-4, -3), "vtotc": power(-4, -3), "bex": between(-2, 0), "betatce": between(-0.5, 0.5), "xti": between(1, 4), "eg": between(0.7, 1.2),
    }),
    "jfet2": ("njf", "pjf", 2, JUNCTION | {
        "vto": between(-3, -0.3), "beta": power(-5, -2), "lambda": power(-3, -1), "p": between(1.5, 3), "q": between(1.5, 2.5), "z": between(0.5, 1.5), "xi": power(1, 3),
        "mxi": power(-2, 0), "delta": power(-3, -1), "vst": power(-2, -0.5), "mvst": power(-2, 0), "n": between(1, 2), "cgs": power(-14, -11), "cgd": power(-14, -11),
        "cds": power(-14, -12), "ibd": power(-14, -10), "vbd": between(0.5, 2), "lfgam": power(-3, -1), "lfg1": power(-3, -2), "lfg2": power(-3, -2), "hfgam": power(-3, -1),
        "hfg1": power(-3, -2), "hfg2": power(-3, -2), "hfeta": power(-3, -1), "hfe1": power(-3, -2), "hfe2": power(-3, -2), "taug": power(-9, -6), "taud": power(-9, -6),
        "xc": between(0, 1), "acgam": power(-3, -1),
    }),
    "mes": ("nmf", "pmf", 1, {name: JUNCTION[name] for name in ("rd", "rs", "fc", "is", "pb")} | {
        "vto": between(-3, -0.3), "beta": power(-4, -2), "b": between(0.1, 1), "alpha": between(1, 4), "lambda": power(-3, -1), "cgs": power(-14, -11), "cgd": power(-14, -11),
    }),
    # Its level is drawn too: Shur's model for a uniform channel, a two-layer or delta-doped one, and a unified one.
    "mesa": ("nmf", "nmf", 2, HETERO | {
        "level": one(2, 3, 4), "vto": between(-2, -0.3), "beta": power(-3, -1.5), "tc": power(-3, -1), "alpha": power(-3, -1), "theta": power(-3, -1), "n": between(1, 1.5), "ri": power(0, 2),
        "rf": power(0, 2), "ks": power(-3, -1), "vsg": power(-2, 0), "ag": power(-2, 0), "d": power(-7.2, -6.7), "nd": power(23, 23.6), "du": power(-7.7, -7.2), "ndu": power(21.5, 22.5),
        "th": power(-8.3, -7.7), "ndelta": power(24.5, 25), "delta": between(3, 6), "cas": between(0.5, 1.5), "cbs": between(0.5, 1.5), "phib": between(0.4, 0.6), "phib1": power(-5, -4),
        "astar": power(4.3, 4.9), "ggr": power(1, 2), "xchi": between(0.02, 0.05), "rtc1": power(-4, -3), "rtc2": power(-7, -6), "tvto": power(-4, -3), "tlambda": between(300, 3000),
        "teta0": between(300, 3000), "teta1": power(-4, -3), "tmu": between(0, 100), "xtm0": between(0, 1), "xtm1": between(0, 1), "xtm2": between(0, 1), "zeta": between(0.8, 1.2),
        "mu1": power(-4, -2), "mu2": power(-4, -2), "lambdahf": power(-3, -1), "tf": between(0, 60), "flo": power(5, 7), "delfo": power(4, 6),
    }),
    "hfet1": ("nhfet", "phfet", 5, HETERO | LAYERS | {
        "rgs": power(1, 3), "rgd": power(1, 3), "js1d": power(-2, 1), "js1s": power(-2, 1), "js2d": power(5, 7), "js2s": power(5, 7), "m1d": between(1.1, 1.5), "m1s": between(1.1, 1.5),
        "m2d": between(5, 8), "m2s": between(5, 8), "ggr": power(1, 2), "astar": power(4.3, 4.9), "phib": between(0.4, 0.6), "talpha": between(800, 1600), "mt1": between(2, 5), "mt2": between(7, 12),
        "ck1": between(0.5, 1.5), "ck2": power(-2, 0), "cm1": between(2, 4), "cm2": power(-2, 0), "cm3": between(0.1, 0.3), "a1": power(-2, 0), "a2": power(-2, 0), "mv1": between(2, 4),
        "cds": power(-15, -13), "gatemod": one(0, 1), "tf": between(0, 60),
    }),
    "hfet2": ("nhfet", "phfet", 6, HETERO | LAYERS | {"n": between(1, 6), "js": power(-4, 0), "ggr": power(-4, 1), "cf": power(-15, -13), "knmax": power(12, 14)}),
}
TEMPERATURE = {"temp": between(-40, 120), "dtemp": between(-20, 40)}
MOS_ELEMENT = TEMPERATURE | {
    "l": power(-6, -4), "w": power(-6, -4), "m": one(2, 3), "ad": power(-12, -9), "as": power(-12, -9), "pd": power(-6, -3), "ps": power(-6, -3), "nrd": power(-1, 1),
    "nrs": power(-1, 1),
}
JFET_ELEMENT = TEMPERATURE | {"area": power(-1, 1), "m": one(2, 3)}
ELEMENTS = {"mes": {"area": power(-1, 1), "m": one(2, 3)}, "mesa": {"l": power(-6.3, -5.3), "w": power(-5, -4), "dtemp": between(-20, 40), "ts": between(-40, 120), "td": between(-40, 120), "m": one(2, 3)}}
ELEMENTS |= {name: TEMPERATURE | {"l": power(-6.3, -5.3), "w": power(-5, -4), "m": one(2, 3)} for name in ("hfet1", "hfet2")}
# What ngspice takes at 0 too, and a user may write so.
ZERO = set("""gamma vto cbd cbs cj cjsw js nss lambda lambda0 lambda1 gamma1 sigma kappa theta eta delta nfs vmax xj uexp cgso cgdo cgbo ld delvto wd xl xw ad as pd ps nrd nrs
    cgs cgd cds hfgam lfgam hfeta hfe1 hfe2 hfg1 hfg2 lfg1 lfg2 taug taud xc mxi vst mvst acgam ibd tcv vtotc bex betatce xti""".split())
# Drain, gate, source, bulk of an n channel.
# Every bias forward and with drain and source exchanged; a MOS transistor's bulk a little forward, and rest, besides.
MOS_BIASES = [(vd, vg, 0, 0) for vg in (0.4, 1.1, 1.9, 3.1, 5.2) for vd in (0.13, 1.7, 5.1)]
JFET_BIASES = [(vd, vg, 0, 0) for vg in (-3.3, -2.1, -1.2, -0.6, 0, 0.3) for vd in (0.13, 1.7, 5.1)]
HETERO_BIASES = [(vd, vg, 0, 0) for vg in (-1.4, -0.4, 0, 0.3, 0.6, 0.9) for vd in (0.13, 0.8, 2.1)]
for biases in (MOS_BIASES, JFET_BIASES, HETERO_BIASES):
    biases += [(vs, vg, vd, vb) for vd, vg, vs, vb in biases]
MOS_BIASES += [(0.8, 5.2, 2.1, 0), (2.3, 1.3, 0, 0.35), (0.4, 3.3, 0, 0.35), (0, 3.3, 0.4, 0.35), (-0.3, 2.7, 0, 0), (0, 2.2, 0, -1.7)]


def card(kind, seed, number, always):
    """The model's type and values and the element's of card `number`."""
    dice = random.Random(seed * 100000 + number)
    chance = dice.choice((0.1, 0.3, 0.6))
    positive, negative, level, table = MODELS[kind]
    mos = kind.startswith("mos")
    draws = (table, elementOf(kind))
    zero = ZERO - {"gamma", "delta"} if kind in ELEMENTS else ZERO  # there an exponent and a rounding, which the core refuses at 0
    model, element = ({name: 0 if name in zero and dice.random() < 0.1 else draw(dice) for name, draw in values.items() if dice.random() < chance or name in always} for values in draws)
    down = dice.random() < 0.5
    if kind == "mos2" and model.get("vmax") and not model.get("nfs"):
        model["nfs"] = 1e10  # without it ngspice's current jumps at 0 V under the threshold, which is not followed (docs/DECISIONS.md M13)
    if down and mos and "vto" in model:
        model["vto"] = -model["vto"]
    return negative if down else positive, {"level": level} | model, element


def elementOf(kind):
    return ELEMENTS.get(kind, MOS_ELEMENT if kind.startswith("mos") else JFET_ELEMENT)


def biasesOf(kind):
    return MOS_BIASES if kind.startswith("mos") else JFET_BIASES if kind.startswith("jfet") else HETERO_BIASES


def deck(kind, cards, tail):
    """One transistor a card and bias, each on sources of its own."""
    spelled = lambda values: " ".join(f"{name}={value:.6g}" for name, value in values.items())
    lines, mos = [f"* random {kind}"], kind.startswith("mos")
    for number, (channel, model, element) in cards.items():
        lines.append(f".model m{number} {channel}({spelled(model)})")
        sign = -1 if channel.startswith("p") else 1
        for at, volts in enumerate(biasesOf(kind)):
            here = f"{number}_{at}"
            for terminal, value, drive in zip("dgsb", volts, (0.7, 1, 0, 0.4)):
                if mos or terminal != "b":
                    lines.append(f"v{terminal}{here} {terminal}{here} 0 dc {sign * value} ac {drive}")
            nodes = " ".join(terminal + here for terminal in ("dgsb" if mos else "dgs"))
            lines.append(f"{'m' if mos else 'j' if kind.startswith('jfet') else 'z'}{here} {nodes} m{number} {spelled(element)}")
    return "\n".join([*lines, ".options reltol=1e-7 abstol=1e-16 vntol=1e-10 gmin=1e-15", *tail, ".end", ""])


def places(kind, number):
    mos = kind.startswith("mos")
    return [f"v{terminal}{number}_{at}" for at in range(len(biasesOf(kind))) for terminal in ("dgsb" if mos else "dgs")]


SERIES = {"rd", "rs", "rsh", "rg", "rgs", "rgd", "rdi", "rsi", "ri", "rf"}


def purely(kind, model):
    """Whether the part out of phase is the capacitances' alone. A threshold given to an HFET1 of p type changes its sign with every
    analysis of a run (`hfettemp.c:52` multiplies it by the type in place), so its second one is not judged."""
    return kind not in ("mos6", "hfet1") and not SERIES & set(model)


def ngspice(program, kind, folder, cards):
    """Per card its currents at rest and at 1 MHz; None where it did not converge, one card for all."""
    wrote = lambda name, number: os.path.join(folder, f"{name}{number}")
    save = lambda name: [f"wrdata {wrote(name, number)} " + " ".join(f"i({place})" for place in places(kind, number)) for number in cards]
    path = os.path.join(folder, "theirs.cir")
    with open(path, "w") as file:
        file.write(deck(kind, cards, [".control", "option numdgt=12", "set wr_singlescale", "op", *save("rest"), *([] if kind == "mos6" else [SMALL_SIGNAL]), *save("small"), "quit", ".endc"]))
    try:  # a card whose current is no number keeps it stepping its sources for minutes, where a batch takes one second
        subprocess.run([program, "-b", path], capture_output=True, timeout=30)
    except subprocess.TimeoutExpired:
        return None
    if not all(os.path.exists(wrote(name, number)) for name in ("rest", "small") for number in cards):
        return None
    out = {}
    for number in cards:
        rest, small = ([float(word) for word in open(wrote(name, number)).read().split()][1:] for name in ("rest", "small"))
        out[number] = rest, small[1::2]
    return out


def ours(program, kind, folder, cards):
    """The same of the core."""
    read = []
    for analysis in ("op", SMALL_SIGNAL):
        path, answers = os.path.join(folder, "ours.cir"), os.path.join(folder, analysis.split()[0] + ".csv")
        with open(path, "w") as file:
            file.write(deck(kind, cards, ["." + analysis]))
        subprocess.run([program, path, "out=" + answers], capture_output=True, text=True, timeout=300)
        written = [line.strip().split(",") for line in open(answers)] if os.path.exists(answers) else []
        if len(written) < 2:
            return None
        names, row = written[:2]
        read.append(dict(zip(names, map(float, row))))
    return {number: ([read[0][f"i({place})"] for place in places(kind, number)], [read[1][f"i({place})_im"] for place in places(kind, number)]) for number in cards}


def apart(theirs, mine, floor):
    if mine != mine:
        return 1
    return 0 if abs(theirs - mine) <= floor else abs(theirs - mine) / max(abs(theirs), abs(mine))


def compare(programs, kind, cards):
    """The cards that are off, and those one of the two programs has no answer for."""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        theirs, mine = ngspice(programs[1], kind, folder, cards), ours(programs[0], kind, folder, cards)
    if not theirs or not mine:
        if len(cards) == 1:
            return [], [(number, "ours" if theirs else "ngspice") for number in cards]
        names = list(cards)
        halves = [compare(programs, kind, {number: cards[number] for number in part}) for part in (names[:len(names) // 2], names[len(names) // 2:])]
        return halves[0][0] + halves[1][0], halves[0][1] + halves[1][1]
    off, silent = [], []
    backward = lambda at: biasesOf(kind)[at][0] < biasesOf(kind)[at][2]
    for number in cards:
        if any(value != value for part in theirs[number] for value in part):
            silent.append((number, "ngspice"))
            continue
        worst = (0,)
        for which, where, floor in ((0, "at rest", 2e-13 if SERIES & set(cards[number][1]) else 1e-16), (1, "at 1 MHz", 1e-17))[:1 + purely(kind, cards[number][1])]:
            first, second = theirs[number][which], mine[number][which]
            # What is left of larger ones is no more certain than they are: of those of the same transistor, not of the whole card's, where one
            # junction a volt forward hid the small currents of every other bias.
            width = 4 if kind.startswith("mos") else 3
            largest = [max(map(abs, first[at - at % width:at - at % width + width])) for at in range(len(first))]
            # A reversed HFET1 gets the voltage of the wrong end in ngspice (`hfetload.c`: `vds>0?vgs:vgd` after `vds=-vds`).
            lagging = kind == "hfet1" or which and {"taug", "taud"} & set(cards[number][1])
            rows = [(apart(a, b, max(floor, 1e-9 * most)), where, place, a, b) for place, a, b, most in zip(places(kind, number), first, second, largest) if not lagging or not backward(int(place.split("_")[1]))]
            worst = max(worst, *rows, key=lambda row: row[0])
        if worst[0] > APART:
            off.append((number, *worst))
    return off, silent


def main():
    if len(sys.argv) not in (6, 7) or sys.argv[3] not in MODELS:
        sys.stderr.write(__doc__)
        return 2
    programs, kind, count, seed = sys.argv[1:3], sys.argv[3], int(sys.argv[4]), int(sys.argv[5])
    always = sys.argv[6].removeprefix("always=").split(",") if len(sys.argv) == 7 else ()
    cards = {number: card(kind, seed, number, always) for number in range(count)}
    parts = [{number: cards[number] for number in range(first, min(first + 10, count))} for first in range(0, count, 10)]
    with ThreadPoolExecutor(8) as crew:
        judged = list(crew.map(lambda part: compare(programs, kind, part), parts))
    off, silent = ([row for part in judged for row in part[which]] for which in (0, 1))
    given = lambda number: {name if name != "level" or kind != "mesa" else f"level={cards[number][1][name]}" for name in (*cards[number][1], *cards[number][2]) if name != "level" or kind == "mesa"}
    for number, much, where, place, theirs, mine in off:
        print(f"{number}: {much:.1e} {where}, {place}: ngspice {theirs:.6g}, ours {mine:.6g} | {cards[number][0]} {' '.join(sorted(given(number)))}")
    if off:
        share = lambda numbers, name: sum(name in given(number) for number in numbers) / len(numbers)
        lift = sorted(((share([row[0] for row in off], name) - share(cards, name), name) for name in set().union(*map(given, cards))), reverse=True)
        print("commoner among them:", ", ".join(f"{name} +{more:.2f}" for more, name in lift[:6]))
    without = lambda who: sum(row[1] == who for row in silent)
    print(f"{kind}: {len(off)} of {count} cards off by more than {APART}; without an answer: {without('ngspice')} of ngspice's, {without('ours')} of ours {[row[0] for row in silent][:12]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
