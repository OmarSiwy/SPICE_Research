"""Operating points beside nodes that only capacitors hold, and what starts there: circuits drawn by the thousand, no judge of them a simulator but where it says so.
OURS=<circuit-spice> [BEFORE=<circuit-spice of main>] [NG=<ngspice 47>] floating_nodes.py [how many a kind, 5000] [first seed, 0]     some two minutes; with BEFORE twice that
    linear       resistors, coils, switches open and closed, amplifiers, sources that give nothing or something. The truth in exact fractions: Kirchhoff, and for each island the charge it began with, none.
    transistors  diodes, bipolars, MOS1 and BSIM4 with islands beside them and on their gates. A told point must keep each island's charge, and must be a rest of the same circuit with a source of
                 volts in each island's place, which holds no such node at all; where every source stands still, a `.tran` must stay there. A current into an island: there is no point.
    amplifiers   a stage by formula or of MOS1, a capacitor back to an input that floats. By hand: the point, 1/(j w C) and the stage's gain in `.ac`, the charge that has flowed at the end of a `.tran`.
    junctions    bases, JFET gates and diodes with a capacitor and a current: no islands. ngspice's point of the same deck without its capacitors; only with NG.
    decks/       what the draws have found, each with its answer in its first lines. `known` there, and KNOWN here for the draws, name what is not mended yet.
Exit 1: a wrong point or one where there is none, a wrong analysis, no point where BEFORE has the right one, or something known that is right now: then take its mark away.
Other seeds find deck 3's fault again, one in a thousand circuits with transistors, until it is mended. What is not found is counted and no fault. transient/islands.py is rivals' judge of the linear ones, with other circuits; this file and that one were written without a look at each other."""
import collections, glob, math, os, random, re, subprocess, sys
from concurrent.futures import ThreadPoolExecutor
from fractions import Fraction
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "../switches"))
from rest import run
OURS, BEFORE, NG = (os.environ.get(k) for k in ("OURS", "BEFORE", "NG"))
KNOWN = {("transistors", seed): "deck 3: a wire of three nodes that is not seen to float, silent" for seed in (3, 2301, 3287, 3598, 4031)}
NOTHING = ["0", "dc 0 ac 1", "pulse(0 1u 1n 1n 1n 1u 2u)", "pwl(0 0 1u 1m)", "sin(0 1m 1k)"]
POWERS = {"meg": 6, "f": -15, "p": -12, "n": -9, "u": -6, "m": -3, "k": 3, "g": 9}


def exact(text):
    unit = next((u for u in POWERS if text.endswith(u)), "")
    return Fraction(text[:len(text) - len(unit)]) * Fraction(10) ** POWERS.get(unit, 0)


def told(text, program):
    """(the plots, "") of a deck that was run to its end, or (None, why not)."""
    status, said, plots = run(text, program)
    if status == 0 and plots: return plots, ""
    return None, "not found" if status == 1 else f"wrong: exit {status}"


# Linear circuits. A part is (kind, name, nodes, value); C dx/dt + G x = b.
def reduced(rows):
    rows, pivots = [r[:] for r in rows], []
    for c in range(len(rows[0])):
        at = len(pivots)
        k = next((i for i in range(at, len(rows)) if rows[i][c]), None)
        if k is None: continue
        rows[at], rows[k] = rows[k], rows[at]
        rows[at] = [x / rows[at][c] for x in rows[at]]
        for i in range(len(rows)):
            if i != at and rows[i][c]: rows[i] = [x - rows[i][c] * y for x, y in zip(rows[i], rows[at])]
        pivots.append(c)
        if len(pivots) == len(rows): break
    return rows, pivots


def truth(parts):
    """The volts by node; None where there is no point, "free" where the equations leave one open. A row l with l G = 0 is a charge that nothing but l b can change."""
    nodes = sorted({n for p in parts for n in p[2]} - {"0"})
    branches = [p for p in parts if p[0] in "VLE"]
    size, at = len(nodes) + len(branches), {n: i for i, n in enumerate(nodes)}
    G, C = ([[Fraction(0)] * size for _ in range(size)] for _ in "GC")
    b = [Fraction(0)] * size

    def add(matrix, row, column, value):
        if "0" not in (row, column): matrix[at.get(row, row)][at.get(column, column)] += value
    for kind, _, n, v in parts:
        if kind in "RC":
            for x, y, s in ((n[0], n[0], 1), (n[1], n[1], 1), (n[0], n[1], -1), (n[1], n[0], -1)): add(G if kind == "R" else C, x, y, s * (1 / v if kind == "R" else v))
        elif kind == "I":
            for x, s in ((n[0], -1), (n[1], 1)):
                if x != "0": b[at[x]] += s * v
        elif kind == "G":
            for x, s in ((n[0], 1), (n[1], -1)): add(G, x, n[2], s * v), add(G, x, n[3], -s * v)
    for row, (kind, _, n, v) in enumerate(branches, len(nodes)):
        for x, s in ((n[0], 1), (n[1], -1)): add(G, x, row, s), add(G, row, x, s)
        if kind == "V": b[row] = v
        elif kind == "L": C[row][row] = -v
        else: add(G, row, n[2], -v), add(G, row, n[3], v)
    turned, pivots = reduced([list(column) for column in zip(*G)])
    kept = []
    for free in set(range(size)) - set(pivots):
        l = [Fraction(int(i == free)) for i in range(size)]
        for i, c in enumerate(pivots): l[c] = -turned[i][free]
        kept.append(l)
    if any(sum(x * y for x, y in zip(l, b)) for l in kept): return None
    rows, pivots = reduced([row + [y] for row, y in zip(G, b)] + [[sum(l[i] * C[i][j] for i in range(size)) for j in range(size)] + [Fraction(0)] for l in kept])
    if size in pivots: return None
    return {n: float(rows[pivots.index(at[n])][size]) for n in nodes} if len(pivots) == size else "free"


def card(part, r):
    kind, name, n, v = part
    if kind == "R" and r.random() < .25:  # as a switch, open or closed for certain
        return f"S{name} {n[0]} {n[1]} {'on 0' if v < 1000 else '0 on'} s{name}\n.model s{name} sw(vt=0.5 ron={float(v if v < 1000 else 1)!r} roff={float(v if v >= 1000 else 1e9)!r})"
    return f"{kind}{name} {' '.join(n)} " + (r.choice(NOTHING) if kind == "I" and not v else repr(float(v)))


def draw_linear(seed):
    r = random.Random(f"linear {seed}")
    fed, parts = [f"f{i}" for i in range(r.randint(2, 4))], []
    add = lambda kind, nodes, value: parts.append((kind, str(len(parts)), nodes, exact(value)))
    ohms, farads = ["1m", "10m", "1", "50", "1k", "10k", "1meg", "1g"], ["1f", "20f", "1p", "10p", "1n", "100n", "1u"]
    add("V", ("f0", "0"), r.choice(["0", "1", "5", "-3", "1.8", "12"]))
    for i, node in enumerate(fed[1:], 1):
        add("R", (node, r.choice(fed[:i] + ["0"])), r.choice(ohms))
        if r.random() < .5: add("R", (node, "0"), r.choice(ohms))
        if r.random() < .4: add("C", (node, r.choice(["0", fed[i - 1]])), r.choice(farads))
    others = fed + ["0"]
    for j in range(r.randint(1, 3)):
        island = [f"i{j}{k}" for k in range(r.randint(1, 3))]
        for k in range(1, len(island)): add(*(("R", (island[k], r.choice(island[:k])), r.choice(ohms)) if r.random() < .8 else ("L", (island[k], r.choice(island[:k])), r.choice(["1n", "1u", "1m"]))))
        for _ in range(r.randint(1, 4)): add("C", (r.choice(island), r.choice(others)), r.choice(farads))
        x, node, value = r.random(), r.choice(island), r.choice(["1p", "1n", "1u", "1m"])
        if x < .25: add("I", (r.choice(others), node), "0")
        elif x < .35: add("I", ("0", node), value), add("I", (r.choice(island), r.choice(others)), value) if others[-1] == "0" else add("I", (r.choice(island), "0"), value)
        elif x < .45: add("I", ("0", node), r.choice(["2p", "10n", "1u", "1m"]))
        elif x < .55: add("I", ("0", node), "1u"), add("I", (r.choice(island), "0"), r.choice(["2u", "1.00001u"]))
        elif x < .7: add("R", (node, r.choice(fed + ["0"])), r.choice(["1meg", "100meg", "1g"]))  # a leak, or an open switch: no island
        elif x < .9:
            add("E", (f"o{j}", "0", r.choice(["0", "0", r.choice(fed)]), node), r.choice(["10", "100", "1000"]))
            add("C", (f"o{j}", node), r.choice(farads[1:]))
            if r.random() < .3: add("R", (f"o{j}", node), r.choice(["1meg", "1g", "10k"]))
            if r.random() < .5: add("I", ("0", node), r.choice(["0", "0", "0", "1n"]))
        elif x < .97: add("G", (node, "0", "f0", "0"), "1n")
        others += island
    least = max(p[3] for p in parts if p[0] == "R") / 10 ** 8  # a double cannot hold a milliohm beside a gigaohm, in no simulator
    parts = [(k, m, n, max(v, least) if k == "R" else v) for k, m, n, v in parts]
    return "\n".join(["linear", "Von on 0 1"] + [card(p, r) for p in parts]) + "\n.op\n.end\n", parts


def linear(seed, program):
    text, parts = draw_linear(seed)
    want = truth(parts)
    if want == "free": return "not judged"
    plots, why = told(text, program)
    if want is None: return "told one" if plots else "none, rightly" if why == "not found" else why
    if not plots: return why
    here, scale = plots[0][1], max(1e-3, *map(abs, want.values()))
    far, node = max((abs(here[f"v({n})"][0] - v), n) for n, v in want.items())
    return "right" if far <= 1e-4 * scale + 1e-7 else f"wrong: {node} by {far:.3g} V"


# Transistors.
MODELS = """.model dd d(is=1e-14)
.model ds d(is=1e-9 rs=1m n=1.2)
.model qn npn(is=1e-16 bf=100 vaf=80)
.model qp pnp(is=1e-16 bf=60)
.model mn nmos(level=1 vto=0.7 kp=100u lambda=0.02)
.model mp pmos(level=1 vto=-0.8 kp=40u lambda=0.03)
.model bn nmos(level=54 version=4.8)
.model bp pmos(level=54 version=4.8)
.model jn njf(vto=-2 beta=1e-3 is=1e-14)
"""


def draw_transistors(seed):
    """(cards of what is fed, cards of the islands, capacitors, islands, whether there is a point, whether all sources stand still)"""
    r = random.Random(f"transistors {seed}")
    ohms, count = ["1m", "1m", "10m", "1", "50", "1k", "10k", "100k", "1meg"], iter(range(1, 999))
    fed, core, side, capacitors, point = ["f0"], [f"Vdd f0 0 {r.choice([1.2, 1.8, 3.3, 5])}"], [], [], True
    for i in range(1, r.randint(2, 6)):
        core.append(f"R{next(count)} f{i} {r.choice(fed + ['0'])} {r.choice(ohms)}")
        fed.append(f"f{i}")
    core += [f"R{next(count)} {n} 0 {r.choice(ohms)}" for n in fed[1:] if r.random() < .6]
    islands = [[f"i{j}{k}" for k in range(r.choice([1, 1, 2, 3]))] for j in range(r.randint(1, 3))]
    for w in islands: side += [f"R{next(count)} {b} {a} {r.choice(['10', '333', '4.7k', '100k'])}" for a, b in zip(w, w[1:])]
    any_node, bsim = (lambda: r.choice(fed + ["0"])), False
    for _ in range(r.randint(1, 5)):
        x, gate, (d, s), p = r.random(), r.choice(r.choice(islands)) if r.random() < .6 else any_node(), r.sample(fed + ["0"], 2), r.choice("np")
        if x < .35: core.append(f"D{next(count)} {d} {s} {r.choice(['dd', 'ds'])}")
        elif x < .55: core.append(f"Q{next(count)} {d} {any_node()} {s} q{p}")
        else:
            bsim |= x >= .85
            core.append(f"M{next(count)} {d} {gate} {s} {'0' if p == 'n' else 'f0'} {'b' if x >= .85 else 'm'}{p} w={r.choice(['1u', '10u'])} l={r.choice(['0.1u', '1u']) if x >= .85 else '1u'}")
    others = fed + ["0"]
    for w in islands:  # beside a BSIM4, whose gate has a charge of its own, a nanofarad at least
        capacitors += [(r.choice(w), r.choice(others), r.choice(["1n", "3.3n", "22n", "1u"] if bsim else ["1f", "20f", "1p", "47p", "1n", "1u"])) for _ in range(r.randint(1, 4))]
        others += w
        x, node, i = r.random(), r.choice(w), next(count)
        if x < .3: side.append(f"I{i} {any_node()} {node} {r.choice(NOTHING)}")
        elif x < .4: side += [f"I{i} 0 {node} 1u", f"I{next(count)} {r.choice(w)} 0 1u"]
        elif x < .45: side.append(f"B{i} 0 {node} I=1u*(v(f0)-v(f0))")
        elif x < .66:
            point = False
            side.append(f"I{i} 0 {node} {r.choice(['2p', '10p', '1n', '1u', '1m', '-2p', '-1n', '-1m'])}" if x < .6 else f"B{i} 0 {node} I=1u*(v(f0)+0.1)" if x < .63 else f"B{i} 0 {node} I=1n*(v({node})*v({node})+1)")
    still = not re.search("pulse|pwl|sin", "".join(side))
    return core, side + [f"C{next(count)} {a} {b} {c}" for a, b, c in capacitors], capacitors, islands, point, still


def transistors(seed, program):
    core, side, capacitors, islands, point, still = draw_transistors(seed)
    text = "transistors\n" + MODELS + "\n".join(core + side) + "\n"
    plots, why = told(text + ".op\n.end\n", program)
    if not point: return "told one" if plots else "none, rightly" if why == "not found" else why
    if not plots: return why
    here = {"0": 0.0, **{k[2:-1]: v[0] for k, v in plots[0][1].items() if k.startswith("v(")}}
    scale = max(1.0, *map(abs, here.values()))
    for w in islands:
        ends = [(a, b, float(exact(c))) if a in w else (b, a, float(exact(c))) for a, b, c in capacitors if (a in w) != (b in w)]
        off = sum(c * (here[a] - here[b]) for a, b, c in ends) / sum(c for *_, c in ends)
        if abs(off) > 2e-4 * scale: return f"wrong: the charge of {w[0]} by {off:.3g} V"
    fed = [n for n in here if n[0] == "f"]
    driven = [f"Vx{n} {n} 0 {here[n]!r}" for w in islands for n in w] + [f".nodeset v({n})={here[n]!r}" for n in fed]
    plots, why = told("driven\n" + MODELS + "\n".join(core + driven) + "\n.op\n.end\n", program)
    if not plots: return "not judged"
    far, node = max((abs(plots[0][1][f"v({n})"][0] - here[n]), n) for n in fed)
    if far > 2e-3 * scale: return f"wrong: no rest, {node} by {far:.3g} V"
    if still:
        plots, why = told(text + ".tran 1u 200u\n.end\n", program)
        if not plots: return f"wrong: .tran {why}"
        far, node = max((max(abs(y - v[0]) for y in v), k) for k, v in plots[-1][1].items() if k.startswith("v("))
        if far > 2e-3 * scale: return f"wrong: .tran leaves it, {node} by {far:.3g} V"
    return "right"


# Charge amplifiers.
def channel(vg, vd, beta, vt, slope):
    """The current of a MOS1 at a grounded source, by its square law."""
    if vd < 0: return -channel(vg - vd, -vd, beta, vt, slope)
    over = vg - vt
    return 0.0 if over <= 0 else beta * (1 + slope * vd) * ((over - vd / 2) * vd if vd < over else over * over / 2)


def root(f, low, high):
    """Where f, which goes one way, is zero."""
    up = f(high) > 0
    assert (f(low) > 0) != up
    for _ in range(200):
        middle = (low + high) / 2
        if (f(middle) > 0) == up: high = middle
        else: low = middle
    return (low + high) / 2


def stage(r):
    """(cards, the output by the input, how it changes: (gain, None) or (gm, g) into the output, the range of the input)"""
    kind = r.choice(["E", "above", "B", "limited", "nmos", "cmos"])
    if kind in ("E", "above", "B"):
        gain, zero, at = {"E": (r.choice([10., 1e3, 1e5]), 0., 0.), "above": (r.choice([1e3, 1e5]), 1.5, 0.), "B": (r.choice([20., 2e3]), .8, 2.5)}[kind]
        cards = [f"B1 o 0 V={at!r}-{gain!r}*(v(g)-{zero!r})"] if kind == "B" else [f"Vr r 0 {zero!r}", f"E1 o 0 r g {gain!r}"]
        return kind, cards, lambda g: at - gain * (g - zero), lambda g, o: (-gain, None), 1e3, 0
    if kind == "limited":
        k = r.choice([.5, 10., 200.])
        return kind, [f"B1 o 0 V=1.65-1.65*tanh({k!r}*(v(g)-1.2))"], lambda g: 1.65 - 1.65 * math.tanh(k * (g - 1.2)), lambda g, o: (-1.65 * k * (1 - math.tanh(k * (g - 1.2)) ** 2), None), 1e3, 0
    supply, width, slope, vt = r.choice([1.8, 3.3, 5.]), r.choice([2, 10, 50]), r.choice([.01, .05]), r.choice([.4, .7])
    n = lambda g, o: channel(g, o, 1e-4 * width, vt, slope)
    cards = [f"Vdd d 0 {supply}", f"M1 o g 0 0 m1 w={width}u l=1u", f".model m1 nmos(level=1 vto={vt} kp=100u lambda={slope})"]
    if kind == "nmos":
        load = r.choice([1e4, 1e5])
        cards.append(f"RL d o {load!r}")
        current = lambda g, o: (supply - o) / load - n(g, o) - 1e-12 * o  # with gmin across each channel, as every SPICE has it
    else:
        cards += [f"M2 o g d d m2 w={width}u l=1u", f".model m2 pmos(level=1 vto={-vt} kp=100u lambda={slope})"]
        current = lambda g, o: n(supply - g, supply - o) - n(g, o) + 1e-12 * (supply - 2 * o)
    h = 1e-6
    return kind, cards, lambda g: root(lambda o: current(g, o), -1.0, supply + 1), lambda g, o: ((current(g + h, o) - current(g - h, o)) / 2 / h, (current(g, o + h) - current(g, o - h)) / 2 / h), 20.0, supply


def amplifiers(seed, program):
    r = random.Random(f"amplifiers {seed}")
    kind, cards, out, change, wide, supply = stage(r)
    back, ground, above, across = r.choice([1e-13, 1e-12, 1e-11, 1e-9]), r.choice([0, 1e-13, 1e-12, 1e-11]), r.choice([0, 0, 1e-12]) if supply else 0, r.choice([0, 0, 0, 1e6, 1e9])
    cards += [f"{name} {nodes} {value!r}" for name, nodes, value in (("Cb o", "g", back), ("Cg g", "0", ground), ("Cd g", "d", above), ("Rb o", "g", across)) if value]
    charge = lambda g: back * (g - out(g)) + ground * g + above * (g - supply)
    end = 1e-3 if back > 1e-10 else 1e-5
    peak = r.choice([1, -1]) * r.choice([.1, .6]) * max(back, ground, above) * (supply or 3) / end
    x, leak, held, flowed, none = r.random() * (.75 if across else 1), 0, None, 0.0, False
    if x < .25: source = ["I1 0 g dc 0 ac 1"]
    elif x < .45: source, flowed = [f"I1 0 g pulse(0 {peak!r} {end * .1!r} {end * .01!r} {end * .01!r} {end * .1!r} {end * 10!r}) ac 1"], peak * end * .11
    elif x < .6: source, flowed = [f"I1 0 g pwl(0 0 {end * .1!r} 0 {end * .2!r} {peak!r} {end * .3!r} {-peak / 2!r} {end * .4!r} 0) ac 1"], peak * end * .05
    elif x < .75: source = [f"I1 0 g dc {(i := r.choice([1e-12, 1e-9, 1e-6, 1e-3]))!r} ac 1", f"I2 g 0 {i!r}"]
    elif x < .85: source, none = [f"I1 0 g dc {2 * (i := r.choice([5e-12, -1e-9, 1e-6]))!r} ac 1", f"I2 g 0 {i!r}"], True
    elif x < .93: held, leak = r.choice([0., .5, 1.]), 1e-6; source = [f"B9 0 g I=1u*({held!r}-v(g))", "I1 0 g dc 0 ac 1"]
    else: source, none = ["B9 0 g I=1u*(v(g)*v(g)+0.01)", "I1 0 g dc 0 ac 1"], True
    text = "amplifier\n" + "\n".join(cards + source) + "\n.option reltol=1e-5\n"
    plots, why = told(text + ".op\n.end\n", program)
    if none: return "told one" if plots else "none, rightly" if why == "not found" else why
    if not plots: return why + (", limited" if kind == "limited" else "")
    g = held if held is not None else root(lambda g: g - out(g), -wide, wide) if across else root(charge, -wide, wide)
    o, here = out(g), plots[0][1]
    if abs(here["v(g)"][0] - g) > 1e-4 or abs(here["v(o)"][0] - o) > 3e-4 * max(1, abs(o)): return f"wrong: g {here['v(g)'][0]:.6g} o {here['v(o)'][0]:.6g}, by hand {g:.6g} {o:.6g}"
    plots, why = told(text + ".ac dec 1 1k 1g\n.end\n", program)
    if not plots: return f"wrong: .ac {why}"
    gm, load = change(g, o)
    for f, there in zip(plots[-1][1]["#"], plots[-1][1]["v(o)"]):
        w = 2j * math.pi * abs(f)
        feedback, inward = w * back + (1 / across if across else 0), w * (ground + above) + leak
        want = gm / (feedback * (1 - gm) + inward) if load is None else (feedback + gm) / ((feedback + inward) * (feedback - load) - feedback * (feedback + gm))
        if abs(there - want) > 2e-3 * abs(want) + 1e-12: return f"wrong: .ac at {abs(f):.3g} Hz {abs(there):.4g}, by hand {abs(want):.4g}"
    if across and flowed: return "right"  # what a resistor lets go is no charge that stays
    plots, why = told(text + f".tran {end / 200!r} {end!r}\n.end\n", program)
    if not plots: return f"wrong: .tran {why}"
    want = o if held is not None or not flowed else out(root(lambda x: charge(x) - charge(g) - flowed, -wide, wide))
    there = plots[-1][1]["v(o)"][-1]
    return "right" if abs(there - want) <= 2e-3 * max(1, abs(want)) else f"wrong: .tran ends at {there:.5g} V, by hand {want:.5g}"


def junctions(seed, program):
    r = random.Random(f"junctions {seed}")
    kinds = {"npn": "RL d c {r}|Q1 c x 0 qn|I1 0 x {i}", "pnp": "RL c 0 {r}|Q1 c x d qp|I1 x 0 {i}", "darlington": "RL d c {r}|Q1 c x y qn|Q2 c y 0 qn|I1 0 x {i}", "follower": "RL c 0 {r}|Q1 d x c qn|I1 0 x {i}",
             "diode": "RL c 0 {r}|D1 x c dd|I1 0 x {i}", "back": "RL d c {r}|D1 0 x dd|I1 x 0 {i}", "jfet": "RL d c {r}|J1 c x 0 jn|I1 0 x {i}", "mirror": "RL d c {r}|M1 x x 0 0 mn w=10u l=1u|M2 c x 0 0 mn w=10u l=1u|I1 0 x {i}"}
    core = f"Vdd d 0 {r.choice([1.8, 3.3, 5, 12])}\n" + r.choice(list(kinds.values())).format(r=r.choice(["100", "1k", "10k", "100k"]), i=r.choice(NOTHING[:3] + ["2p", "100p", "10n", "1u", "30u"])).replace("|", "\n")
    side = "".join(f"C{k} x {r.choice('0dc')} {r.choice(['10f', '1p', '1n', '1u'])}\n" for k in range(r.randint(1, 3))) + r.choice(["", "C8 z d 1p\nC9 z x 2p\n"])
    said = subprocess.run([NG, "-b"], input=f"junctions\n{MODELS}{core}\n.op\n.print op v(x) v(c)\n.end\n", capture_output=True, text=True).stdout
    want = {m[1]: float(m[2]) for m in re.finditer(r"^\s*(?:v\()?([xc])\)?(?: =)?\s+(\S+)$", said, re.M)}
    if len(want) != 2: return "not judged"
    plots, why = told(f"junctions\n{MODELS}{core}\n{side}.op\n.end\n", program)
    if not plots: return why
    here = {k[2:-1]: v[0] for k, v in plots[0][1].items() if k.startswith("v(")}
    if "z" in here: want["z"] = (here["d"] + 2 * here["x"]) / 3
    far, node = max((abs(here[n] - v) / max(1, abs(v)), n) for n, v in want.items())
    return "right" if far <= 2e-3 else f"wrong: {node} {here[node]:.5g}, {want[node]:.5g} by ngspice or its capacitors"


def deck(path, program):
    """(verdict, what is known of it): `* rest: node=volts ...` and `* known: ...` in its first lines."""
    text = open(path).read()
    want, known = re.search(r"(?m)^\* rest: (.*)", text)[1], re.search(r"(?m)^\* known: (.*)", text)
    plots, why = told(text, program)
    if plots:
        off = [f"{n} {plots[0][1][f'v({n})'][0]:.6g} for {v}" for n, v in (x.split("=") for x in want.split()) if abs(plots[0][1][f"v({n})"][0] - float(v)) > 1e-3 * max(1, abs(float(v)))]
        why = "wrong: " + ", ".join(off) if off else "right"
    return why, known and known[1]


if __name__ == "__main__":
    if not OURS: sys.exit(__doc__)
    many, first = (int(a) for a in (sys.argv[1:] + ["5000", "0"][len(sys.argv) - 1:])[:2])
    faults = []
    for path in sorted(glob.glob(HERE + "/decks/*.cir")):
        verdict, known = deck(path, OURS)
        name = os.path.basename(path)
        print(f"{'known' if known and verdict != 'right' else 'ok   ' if verdict == 'right' else 'FAULT'}  {name}: {verdict}" + (f" ({known})" if known else ""))
        if known and verdict == "right": faults.append(f"{name} is right now: take its `known` away")
        elif not known and verdict != "right": faults.append(f"{name}: {verdict}")
    for judge in (linear, transistors, amplifiers, junctions):
        if judge is junctions and not NG: print("junctions: not judged, for NG is not given"); continue
        with ThreadPoolExecutor(8) as pool:
            ours = list(pool.map(lambda s: judge(s, OURS), range(first, first + many)))
            before = list(pool.map(lambda s: judge(s, BEFORE), range(first, first + many))) if BEFORE else ours
        table = collections.Counter((a.split(":")[0], b.split(":")[0]) for a, b in zip(ours, before))
        print(f"{judge.__name__}, {many} from {first}: " + "; ".join(f"{n} {a}" + (f" (main: {b})" if a != b else "") for (a, b), n in table.most_common()))
        for seed, (a, b) in enumerate(zip(ours, before), first):
            name, known = f"{judge.__name__} {seed}", KNOWN.get((judge.__name__, seed))
            if known and a == "right": faults.append(f"{name} is right now: take it out of KNOWN")
            elif known: print(f"known  {name}: {a} ({known})")
            elif a.startswith(("wrong", "told one")) or a.startswith("not found") and b == "right": faults.append(f"{name}: {a}" + (f", main: {b}" if BEFORE else ""))
    for fault in faults[:40]: print("FAULT ", fault)
    sys.exit(bool(faults))
