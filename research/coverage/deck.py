"""One circuit, written once, rendered for ngspice as a user would write it and for the core's timing driver.

The core's text is `research/vs-ngspice/deck.zig`'s. What the core has no way in for is said, never left out:
`Unsupported` names it, and the table counts it as a refusal. Where an exact equivalent exists the core gets that and
`Deck.stood_in` says so: a current source that moves in time (every model is given time zero) is a voltage source and a
transconductance; a mutual inductance (no instance can be bound to a coil's current) is its leakage, its magnetising
coil and an ideal transformer of two controlled sources.
"""
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "vs-ngspice"))
import compare  # noqa: E402  (its BSIM4 cards)

# Per kind of the core: ngspice's letter, its .model type by the sign of the `type` parameter, what its line starts with,
# and the parameters that stand on the instance.
KINDS = {
    "bsim4va": ("m", ("pmos", "nmos"), "level=14 version=4.8.2 ", ("w", "l", "ad", "as", "pd", "ps", "nf")),
    "mos1": ("m", ("pmos", "nmos"), "level=1 ", ("w", "l", "ad", "as", "pd", "ps")),
    "mos3": ("m", ("pmos", "nmos"), "level=3 ", ("w", "l", "ad", "as", "pd", "ps")),
    "b3soidd": ("m", ("pmos", "nmos"), "level=56 ", ("w", "l", "nrd", "nrs")),
    "b3soifd": ("m", ("pmos", "nmos"), "level=55 ", ("w", "l", "nrd", "nrs")),
    "gummel_poon": ("q", ("pnp", "npn"), "", ("area",)),
    "vbic13_4t": ("q", ("pnp", "npn"), "level=4 ", ()),
    "mos2": ("m", ("pmos", "nmos"), "level=2 ", ("w", "l", "ad", "as", "pd", "ps", "nrd", "nrs")),
    "diode": ("d", ("d", "d"), "", ("area",)),
    "jfet": ("j", ("pjf", "njf"), "", ("area",)),
    "vdmos": ("m", ("vdmos", "vdmos"), "", ()),
    # ngspice has no PSP103 of its own: the same file through OSDI.
    "psp103": ("n", ("psp103va", "psp103va"), "", ("w", "l")),
    "bsimcmg": ("n", ("bsimcmg", "bsimcmg"), "", ("l", "nfin")),
    "asmhemt": ("n", ("asmhemt", "asmhemt"), "", ("w", "l")),
}


# What the core's file calls a parameter that ngspice's card calls otherwise.
NAMES = {"gummel_poon": {"vje": "pe", "vjc": "pc", "vjs": "ps"}, "jfet": {"type": "jtype"}, "vdmos": {"type": "ty"}, "diode": {"mj": "m"}}
# What the core's files take of a parameter for which ngspice takes more: the value brought inside, for both programs.
INSIDE = {"mos2": {"mj": (0.0, 0.99), "ld": (0.0, 1.0)}, "mos3": {"fc": (1e-6, 1.0)}}
# `unmapped` of build/models.zig, and HICUM L2, which is not on that list and does not compile (evaluate.zig, a comptime branch quota).
NOT_BUILT = {"bsimcmg", "asmhemt", "hicumL2_va"}


class Unsupported(Exception):
    """The core has no way in for something the circuit holds."""


def num(value):
    return repr(float(value))


class Deck:
    def __init__(self, title):
        self.title, self.nodes, self.known = title, [], {"0"}
        self.models, self.lines, self.items, self.stood_in = {}, {}, [], []
        self.analysis, self.watch, self.nodesets, self.starts, self.options = ("op",), [], [], [], {}

    def node(self, name):
        name = str(name).lower()
        if name not in self.known:
            self.known.add(name)
            self.nodes.append(name)
        return name

    def add(self, kind, nodes, *values):
        self.items.append((kind, [self.node(n) for n in nodes], values))

    # Sources: `shape` is ("dc", v), ("pulse", v1, v2, delay, rise, fall, width, period), ("sin", offset, amplitude, hertz), ("exp", from, to, delay, rise, delay, fall) or ("pwl", [(t, v), ...]).
    def v(self, name, plus, minus, shape, ac=None): self.add("v", (plus, minus), name, shape, ac)
    def i(self, name, plus, minus, shape): self.add("i", (plus, minus), name, shape)
    def r(self, a, b, ohms): self.add("r", (a, b), ohms)
    def c(self, a, b, farads): self.add("c", (a, b), farads)
    def l(self, a, b, henries, name=None): self.add("l", (a, b), henries, name)
    def k(self, one, other, coupling): self.items.append(("k", [], (one, other, coupling)))
    def e(self, plus, minus, cp, cn, gain): self.add("e", (plus, minus, cp, cn), gain)
    def g(self, plus, minus, cp, cn, siemens): self.add("g", (plus, minus, cp, cn), siemens)
    def b(self, plus, minus, amperes): self.add("b", (plus, minus), amperes)  # `amperes` an expression of ngspice's
    def line(self, a, b, ohms, delay): self.add("line", (a, b), ohms, delay)
    def switch(self, a, b, cp, cn, on, off, threshold, band): self.add("switch", (a, b, cp, cn), on, off, threshold, band)

    def toggle(self, clock, out): self.add("toggle", (clock, out))

    def model(self, name, kind, **parameters):
        """A card: `kind` the core's model name, `type` +1 or -1 where it has one."""
        self.models[name] = (kind, parameters)

    def bsim4(self, name, polarity, **more):
        """The testbed's BSIM4 card, whose two sides `compare.card` keeps (ngspice's units are not the model file's); `more` goes to both."""
        line, parameters = compare.card(polarity)
        self.models[name] = ("bsim4va", dict(parameters) | more)
        self.lines[name] = f".model {name} " + line.split(None, 2)[2] + "".join(f" {k}={num(v)}" for k, v in more.items())

    def x(self, model, *nodes, m=1, **geometry):
        """An instance: its terminals in the order both programs share."""
        self.add("x", nodes, model, geometry, m)

    def transistors(self):
        return sum(1 for kind, _, _ in self.items if kind == "x")

    # ---- the core ----

    def bring_inside(self):
        for kind, parameters in self.models.values():
            for name, (low, high) in INSIDE.get(kind, {}).items():
                value = parameters.get(name, low)
                if not low <= value <= high:
                    parameters[name] = min(max(value, low), high)
                    self.stand_in(f"{kind} {name}={value:g} (out of the core's range) made {parameters[name]:g} in both")

    def core_text(self, step_max=0):
        coils = {values[1]: (nodes, values[0]) for kind, nodes, values in self.items if kind == "l" and values[1]}
        wound = {}
        for kind, _, values in self.items:
            if kind == "k":
                if values[0] in wound or values[1] in wound:
                    raise Unsupported("three coupled coils: no instance can be bound to a coil's current")
                wound[values[0]] = wound[values[1]] = values
        cards, lines, extra = {}, [], []

        def card(kind, parameters, geometry):
            key = (kind, tuple(sorted(parameters.items())), tuple(sorted(geometry.items())))
            return cards.setdefault(key, [f"c{len(cards)}", 0])

        def x(kind, parameters, geometry, m, nodes):
            entry = card(kind, parameters, geometry)
            entry[1] += 1
            lines.append(f"x {entry[0]} {num(m)} {' '.join(nodes)}")

        def source(plus, minus, shape):
            what, *values = shape
            if what == "dc":
                return f"vdc {plus} {minus} {num(values[0])}"
            if what == "pulse":
                return f"vpulse {plus} {minus} {' '.join(map(num, values))}"
            if what == "sin":
                values = (list(values) + [0, 0, 0])[:6]
                return f"vsine {plus} {minus} {' '.join(map(num, values))}"
            if what == "exp":  # what is left out or zero is ngspice's: the step, and the fall a step after the rise
                step = self.analysis[1] if self.analysis[0] == "tran" else 1.0
                low, high, rise_at, rise, fall_at, fall = (list(values) + [0] * 4)[:6]
                rise_at = rise_at or step
                return f"vexp {plus} {minus} {' '.join(map(num, (low, high, rise_at, rise or step, fall_at or rise_at + step, fall or step)))}"
            if what != "pwl":
                raise Unsupported(f"a source of the shape {what.upper()}")
            return f"vpwl {plus} {minus} {' '.join(num(t) + ' ' + num(v) for t, v in values[0])}"

        for at, (kind, nodes, values) in enumerate(self.items):
            if kind == "v":
                lines.append(source(*nodes, values[1]))
            elif kind == "i":
                if values[1][0] == "dc":
                    amperes = values[1][1]
                    if amperes:
                        ends = nodes if amperes > 0 else nodes[::-1]
                        x("isource", {"dc": 1.0}, {}, abs(amperes), ends)
                else:
                    self.stand_in("a current source in time")
                    extra.append(f"i{at}_v")
                    lines.append(source(extra[-1], "0", values[1]))
                    x("vccs", {"gain": 1.0}, {}, 1, [*nodes, extra[-1], "0"])
            elif kind in "rc":
                if nodes[0] != nodes[1]:  # one with both ends on a node says nothing, and the core asserts there is none
                    lines.append(f"{kind} {nodes[0]} {nodes[1]} {num(values[0])}")
            elif kind == "l":
                if values[1] not in wound:
                    lines.append(f"l {nodes[0]} {nodes[1]} {num(values[0])}")
            elif kind == "k":
                self.stand_in("a mutual inductance")
                (a, b), first = coils[values[0]]
                (c, d), second = coils[values[1]]
                tight, turns = values[2] ** 2, values[2] * math.sqrt(first / second)
                extra += [f"k{at}_m", f"k{at}_s"]
                lines.append(f"l {a} {extra[-2]} {num((1 - tight) * first)}")
                lines.append(f"l {extra[-2]} {b} {num(tight * first)}")
                # The far winding: 1 / turns of the magnetising voltage, its current carried back.
                x("vcvs", {"gain": 1 / turns}, {}, 1, [c, extra[-1], extra[-2], b])
                x("cccs", {"gain": 1 / turns}, {}, 1, [extra[-2], b, d, extra[-1]])
            elif kind == "e":
                x("vcvs", {"gain": values[0]}, {}, 1, nodes)
            elif kind == "g":
                x("vccs", {"gain": values[0]}, {}, 1, nodes)
            elif kind == "b":
                raise Unsupported("a behavioural expression: its tape is an array, and a card takes named numbers")
            elif kind == "x":
                core_kind, parameters = self.models[values[0]]
                if core_kind in NOT_BUILT:
                    raise Unsupported(f"{core_kind}: the model does not build into the core")
                if "delvto" in parameters:
                    self.stand_in("delvto (the core's range is 0 to 1) added to vth0 for the core")
                    parameters = dict(parameters)
                    parameters["vth0"] += parameters.pop("delvto")
                names = NAMES.get(core_kind, {})
                x(core_kind, {names.get(k, k): v for k, v in parameters.items()}, values[1], values[2], nodes)
            elif kind == "toggle":
                lines.append(f"toggle {nodes[0]} {nodes[1]}")
            elif kind == "switch":  # as the netlist reader places one: its control a node of its own, whose levels end a step
                on, off, threshold, band = values
                extra.append(f"s{at}_c")
                x("vcvs", {"gain": 1.0}, {}, 1, [extra[-1], "0", *nodes[2:]])
                x("ideal_switch", {"ron": on, "roff": off, "vt": threshold, "vh": band}, {}, 1, [*nodes[:2], extra[-1], "0"])
                lines.append(f"turn {extra[-1]} {num(threshold + band)} {num(2 * band)}")
            elif kind == "line":
                raise Unsupported("a transmission line: no model of one builds")
        head = [f"node {n}" for n in self.nodes + extra]
        for (kind, parameters, geometry), (name, count) in cards.items():
            head.append(f"card {name} {kind} {count} geometry " + " ".join(f"{k}={num(v)}" for k, v in geometry) + " parameters " + " ".join(f"{k}={num(v)}" for k, v in parameters))
        tail = [f"nodeset {n} {num(v)}" for n, v in self.nodesets] + [f"start {n} {num(v)}" for n, v in self.starts]
        what = self.analysis[0]
        if what == "tran":
            tail.append(f"tran {num(self.analysis[1])} {num(self.analysis[2])}" + (f" {num(step_max or self.analysis[3])}" if step_max or len(self.analysis) > 3 else ""))
        elif what == "dc":
            tail.append(f"dc {self.source_row(self.analysis[1])} " + " ".join(map(num, self.analysis[2:])))
        elif what in ("ac", "noise"):
            tail.append(f"ac {self.source_row(self.analysis[1])} {self.analysis[2]} {num(self.analysis[3])} {num(self.analysis[4])}")
        else:
            tail.append("op")
        return "\n".join(head + lines + tail + ["watch " + " ".join(self.watch[:64])]) + "\n"

    def stand_in(self, what):
        if what not in self.stood_in:
            self.stood_in.append(what)

    def source_row(self, name):
        rows = [values[0] for kind, _, values in self.items if kind == "v" or kind == "i" and values[1][0] != "dc"]
        return rows.index(name)

    # ---- ngspice ----

    def elements(self):
        lines = ["* " + self.title]
        for name, (kind, parameters) in self.models.items():
            if name in self.lines:
                lines.append(self.lines[name])
                continue
            letter, types, head, _ = KINDS[kind]
            sign = parameters.get("type", 1)
            words = " ".join(f"{k}={num(v)}" for k, v in parameters.items() if k != "type" or letter == "n")
            if kind == "vdmos":
                head = "nchan " if sign > 0 else "pchan "
            lines.append(f".model {name} {types[sign > 0]} {head}{words}")
        for at, (kind, nodes, values) in enumerate(self.items):
            ends = " ".join(nodes)
            if kind in "vi":
                what, *rest = values[1]
                shape = f"dc {num(rest[0])}" if what == "dc" else f"{what}(" + " ".join(num(y) for y in (rest if what != "pwl" else [y for corner in rest[0] for y in corner])) + ")"
                lines.append(f"{values[0]} {ends} {shape}" + (f" ac {num(values[2])}" if kind == "v" and values[2] else ""))
            elif kind == "l":
                lines.append(f"l{values[1] or at} {ends} {num(values[0])}")
            elif kind == "k":
                lines.append(f"k{at} l{values[0]} l{values[1]} {num(values[2])}")
            elif kind in "rceg":
                lines.append(f"{kind}{at} {ends} {num(values[0])}")
            elif kind == "b":
                lines.append(f"b{at} {ends} i={values[0]}")
            elif kind == "line":
                lines.append(f"t{at} {nodes[0]} 0 {nodes[1]} 0 z0={num(values[0])} td={num(values[1])}")
            elif kind == "switch":
                lines += [f".model sw{at} sw ron={num(values[0])} roff={num(values[1])} vt={num(values[2])} vh={num(values[3])}", f"s{at} {ends} sw{at}"]
            elif kind == "toggle":
                raise Unsupported("the core's own flip-flop has no ngspice twin here (built without XSPICE)")
            else:
                letter = KINDS[self.models[values[0]][0]][0]
                parallel = f" m={num(values[2])}" if values[2] != 1 else ""
                lines.append(f"{letter}{at} {ends} {values[0]} " + " ".join(f"{k}={num(v)}" for k, v in values[1].items()) + parallel)
        lines += [f".nodeset v({n})={num(v)}" for n, v in self.nodesets] + [f".ic v({n})={num(v)}" for n, v in self.starts]
        return lines

    def ngspice_text(self, out, solver="", threads=0, options="", step_max=0, osdi=()):
        lines = self.elements() + [f".options acct {solver} {options}".rstrip(), ".control"] + [f"pre_osdi {path}" for path in osdi]
        lines += [f"set num_threads={threads}"] if threads else []
        lines += ["set wr_singlescale", "set wr_vecnames", "option numdgt=17"]
        what, watch = self.analysis[0], " ".join(f"v({n})" for n in self.watch)
        if what == "tran":
            cap = step_max or (self.analysis[3] if len(self.analysis) > 3 else 0)
            lines.append(f"tran {num(self.analysis[1])} {num(self.analysis[2])}" + (f" 0 {num(cap)}" if cap else "") + (" uic" if self.starts else ""))
        elif what == "dc":
            lines.append(f"dc {self.analysis[1]} " + " ".join(map(num, self.analysis[2:])))
        elif what == "ac":
            lines.append(f"ac dec {self.analysis[2]} {num(self.analysis[3])} {num(self.analysis[4])}")
            watch = " ".join(f"vr({n}) vi({n})" for n in self.watch)
        elif what == "noise":
            lines.append(f"noise v({self.watch[0]}) {self.analysis[1]} dec {self.analysis[2]} {num(self.analysis[3])} {num(self.analysis[4])} 1")
            lines += ["setplot noise1"]
            watch = "onoise_spectrum"
        else:
            lines.append("op")
        return "\n".join(lines + ["rusage all", f"wrdata {out} {watch}", "quit", ".endc", ".end"]) + "\n"


def fet(deck, model, micrometres, drain, gate, source, bulk, length=0.1, m=1):
    """A BSIM4 of the testbed's layout rule."""
    w, l = micrometres * 1e-6, length * 1e-6
    deck.x(model, drain, gate, source, bulk, m=m, w=w, l=l, ad=w * 0.25e-6, **{"as": w * 0.25e-6}, pd=2 * w + 0.5e-6, ps=2 * w + 0.5e-6)


def of(description, title):
    """A `compare.Description` as a Deck, to change one thing in it."""
    d = Deck(title)
    for n in description.nodes:
        d.node(n)
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    for name, plus, minus, (kind, values), amplitude in description.sources:
        d.v(name, plus, minus, ("dc", values) if kind == "dc" else ("pulse", *values), amplitude)
    for a, b, henries in description.inductors:
        d.add("l", (a, b), henries, None)
    for a, b, ohms in description.resistors:
        d.r(a, b, ohms)
    for a, b, farads in description.capacitors:
        d.c(a, b, farads)
    for name, *ends in description.transistors:
        d.x(compare.card_of(name), *ends, m=description.multiplier, **compare.GEOMETRY[name])
    d.analysis, d.watch, d.nodesets = tuple(description.analysis), list(description.watch or d.nodes[:: max(1, len(d.nodes) // 24)][:24]), list(description.nodesets)
    return d


def of_text(path, title):
    """A deck in the driver's text (the testbed's cases, a layout) as a Deck."""
    d, sizes = Deck(title), {}
    d.bsim4("nch", "nch")
    d.bsim4("pch", "pch")
    for line in open(path):
        w = line.split()
        if not w:
            continue
        if w[0] == "node":
            d.node(w[1])
        elif w[0] == "card":
            sizes[w[1]] = (w[1].split("_")[0], {k: float(v) for k, v in (f.split("=") for f in w[w.index("geometry") + 1:w.index("parameters")])})
        elif w[0] == "vdc":
            d.v(f"v{len(d.items)}", w[1], w[2], ("dc", float(w[3])))
        elif w[0] == "vpulse":
            d.v(f"v{len(d.items)}", w[1], w[2], ("pulse", *map(float, w[3:])))
        elif w[0] in "rcl":
            d.add(w[0], w[1:3], *((float(w[3]),) if w[0] != "l" else (float(w[3]), None)))
        elif w[0] == "m":
            card, geometry = sizes[w[1]]
            d.x(card, *w[2:6], m=float(w[6]) if len(w) > 6 else 1, **geometry)
        elif w[0] == "nodeset":
            d.nodesets.append((w[1], float(w[2])))
        elif w[0] == "start":
            d.starts.append((w[1], float(w[2])))
        elif w[0] == "tran":
            d.analysis = ("tran", *map(float, w[1:]))
        elif w[0] == "op":
            d.analysis = ("op",)
        elif w[0] == "watch":
            d.watch = w[1:]
        else:
            raise ValueError(f"{title}: {line[:60]}")
    d.watch = d.watch or d.nodes[:: max(1, len(d.nodes) // 24)][:24]
    return d
