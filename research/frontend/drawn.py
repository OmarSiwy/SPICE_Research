#!/usr/bin/env python3
"""Formulas, constants in sources, whole decks and transients drawn at random, always the same ones: what nobody thought of writing down as a case.

Usage: python3 -I drawn.py <circuit-spice> [ngspice=<ngspice 47>] [out=<tsv>] [first=<number>] [count=<number>]
A formula is drawn in the reader's language and in Python's at once, and Python judges it: at the top, in a call, and in a B,
an E and a G that read voltages, the last of a body's ports among them. A constant is a formula without a voltage inside a B,
an E or a G, where ngspice has other powers of a negative number than in a parameter (`pwr(-2,3)` is -8 there and 8 here), so
that ngspice judges it on the very same deck. A deck is calls in calls, names that hide each
other, branches, multipliers, folded and commented lines, a `.step` around some. Its oracle is ngspice 47 on the same
circuit written flat by this script: every value a number of Python's, every formula of a voltage in brackets throughout,
one deck a step. So the reader's language is judged by Python and the circuit by ngspice, whose own reading of signs, of `m=`
and of names is not asked. `drawn.tsv` keeps its answers, a constant's under `c`: a deck's number, a checksum of its text, the voltages in order.
A transient, under `t`, is linear parts, diodes and transistors behind one or two sources that move. ngspice's run of fine steps is its oracle: ours of
fine steps is to have the same volts at twelve times, and ours as typed is to err no more than thrice what ngspice errs as typed, which the row holds first.
What is asked of the run as typed is the error of its points, found against our fine run: a straight line between two points, 22 to a period, is 2% of a swing off by itself, whatever the points are worth.
A viewer, a csv read elsewhere and `.meas` go by those lines all the same, so a run over its limit by them is told beside the faults, with both numbers, and is none.
With `ngspice` it is asked instead, for cases from `first` on, and `out` writes the record anew.
Prints every fault with its deck and ends with 1 where there is one.
"""
import ast
import concurrent.futures
import math
import os
import random
import subprocess
import sys
import tempfile
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from corpus import plots_of  # noqa: E402

KNOWN = os.path.join(os.path.dirname(os.path.abspath(__file__)), "drawn.tsv")
COUNT = 200
NEAR = 1e-6
TRANSIENTS = 100
TIMES = 12
FINE_NEAR = 3e-3  # of a node's swing: both programs at a thousandth of the run
TYPED_NEAR = 1e-2
BY_LINES = []  # what is over its limit along the straight lines between its points: a transient's number, and what is printed of it
TIGHT = ".option reltol=1e-9 abstol=1e-15 vntol=1e-12"

# What a formula is made of, in both languages. Every form has a value for any operand and keeps it small enough that a
# rounding stays one. `{n}` and `{m}` are a name or a number alone: a sign before a power is the point.
NAMES = "pqwk"
NUMBERS = [("1", "1"), ("2", "2"), ("0.5", "0.5"), ("3k", "3e3"), ("2e-1", "0.2"), ("0.1k", "100.0"), ("7", "7"), (".5", ".5"), ("40m", "0.04"), ("1.5kohm", "1.5e3")]
FORMS = [
    ("({0}+{1})", "({0}+{1})"), ("{0}-{1}", "{0}-{1}"), ("{0}*{1}", "{0}*{1}"), ("{0}/(1+abs({1}))", "{0}/(1+abs({1}))"),
    ("-{n}**2", "-{n}**2"), ("{0}*-{n}**2", "{0}*-{n}**2"), ("{0}--{n}^2", "{0}--{n}**2"), ("{0}+-{n}**2*{1}", "{0}+-{n}**2*{1}"), ("{0}/-(1+{n}**2)", "{0}/-(1+{n}**2)"),
    ("{0}-{n}*-{m}", "{0}-{n}*-{m}"), ("2**-tanh({0})", "2**-tanh({0})"), ("min(abs({0}),9)**2", "min(abs({0}),9)**2"), ("-({0})", "-({0})"), ("{n} - {m}", "{n} - {m}"),
    ("({0}>{1}?{2}:{n})", "(({2}) if ({0})>({1}) else {n})"), ("({0}<={n}?-{m}**2:{1})", "(-{m}**2 if ({0})<={n} else ({1}))"),
    ("({n}>1&&!({0}>2)||{1}>3?{m}:{2})", "({m} if ({n}>1 and not ({0})>2) or ({1})>3 else ({2}))"), ("({0}>1?{1}>1?1:2:3)", "((1 if ({1})>1 else 2) if ({0})>1 else 3)"),
    ("abs({0})", "abs({0})"), ("tanh({0})", "tanh({0})"), ("sqrt(abs({0}))", "sqrt(abs({0}))"), ("ln(1+abs({0}))", "ln(1+abs({0}))"), ("exp(-abs({0}))", "exp(-abs({0}))"),
    ("min({0},{1})", "min({0},{1})"), ("max({0}, {1})", "max({0}, {1})"), ("sin(tanh({0}))", "sin(tanh({0}))"), ("twice({0})", "twice({0})"), ("mix({0},{1})", "mix({0},{1})"),
]
# Powers of what may be negative, for constants, and beside them a bound on their size.
POWERS = [
    ("pwr({0},3)", "abs({0})**3"), ("pwr({0},{m})", "3**9"), ("({0})**3", "abs({0})**3"), ("({0})^2", "abs({0})**2"), ("({0})**0.5", "abs({0})+1"), ("pow({0},3)", "abs({0})**3"),
    ("{0}*-{n}**3", "abs({0})*abs({n})**3"), ("({n}-{m})**3", "abs({n}-{m})**3"), ("twice(pwr({0},3))", "2*abs({0})**3"), ("pwr({0},2)", "abs({0})**2"),
]
# `mix` names its arguments as parameters are named: inside it they are the arguments.
FUNCTIONS = ".func twice(x) {2*x}\n.func mix(p,q) {p+0.5*q}"
VALUES = {"abs": abs, "min": min, "max": max, "tanh": math.tanh, "sqrt": math.sqrt, "ln": math.log, "exp": math.exp, "sin": math.sin, "twice": lambda x: 2 * x, "mix": lambda x, y: x + 0.5 * y}
# Currents and voltages that follow others: slopes so small that a circuit has one answer.
FOLLOWING = [
    ("0.02*{u}/(1+abs({0}))", "0.02*{u}/(1+abs({0}))"), ("2m*(1--{u}**2)", "2e-3*(1--{u}**2)"), ("2m*{u}*-{t}^2", "2e-3*{u}*-{t}**2"), ("2m*max({u},-{t}**2)", "2e-3*max({u},-{t}**2)"),
    ("5m*tanh({u}-{t})+1m*tanh({0})", "5e-3*tanh({u}-{t})+1e-3*tanh({0})"), ("2m*sqrt(1+{u}**2)*({n}>1?1:-1)", "2e-3*sqrt(1+{u}**2)*(1 if {n}>1 else -1)"),
]


class Draw:
    """Choices by `random()` alone, the one method whose numbers Python keeps from release to release."""

    def __init__(self, seed):
        self.next = random.Random(seed).random

    def below(self, count):
        return int(self.next() * count)

    def one(self, of):
        return of[self.below(len(of))]

    def some(self, of, share=0.5):
        return [each for each in of if self.next() < share]

    def atom(self, atoms):
        return self.one(atoms if atoms and self.next() < 0.65 else NUMBERS)

    def formula(self, atoms, depth=0):
        """A formula over `atoms` and numbers, in both languages."""
        if depth == 3 or depth and self.next() < 0.25:
            return self.atom(atoms)
        return self.fill(self.one(FORMS), atoms, depth)

    def fill(self, form, atoms, depth=2, **more):
        parts = [self.formula(atoms, depth + 1) for _ in range(3)]
        more = {"n": self.atom(atoms), "m": self.atom(atoms), **more}
        return tuple(text.format(*(part[k] for part in parts), **{name: pair[k] for name, pair in more.items()}) for k, text in enumerate(form))


def atoms_of(names):
    return [(name, name) for name in names]


def worth(python, scope, volts=None):
    return float(eval(python, {"__builtins__": {}, **VALUES, "v": volts}, dict(scope)))  # noqa: S307 (this script's own text)


# ---- formulas ----


def formula_case(number):
    """A deck of one formula, the node or the difference it is read at, and its value."""
    draw = Draw(number)
    scope = {"p": 2.5, "q": 0.4, "w": -3.0, "k": 7.0}
    volts = lambda plus, minus="0": {**scope, "0": 0.0}[plus] - {**scope, "0": 0.0}[minus]
    names, reads = atoms_of(NAMES), [(f"v({a})", f"v('{a}')") for a in NAMES] + [("v(p,w)", "v('p','w')")]
    place = number % 5
    written, python = draw.formula(names if place < 2 else names[:2] + reads)
    head = "t\n" + FUNCTIONS + "\n.param " + " ".join(f"{name}={{{value}}}" for name, value in scope.items()) + "\n" + "".join(f"v{name} {name} 0 {value}\n" for name, value in scope.items())
    other = "\n.subckt behind a b\nr1 a b 1\n.ends\n"
    body = {
        0: f"v1 o 0 {{{written}}}\n",
        1: f"x1 o s w={{w}} k={{p+4.5}}\n.subckt s o w=9 k=9\n.param q={{0.8-0.4}}\nv1 o 0 '{written}'\n.ends\n",
        2: f"b1 o 0 v={{{written}}}\n",
        3: f"x1 o p q w k s\n.subckt s o p q w k\ne1 o 0 vol='{written}'\n.ends{other}",
        4: f"x1 o p q w k s\n.subckt s o p q w k\ng1 0 m cur='{written}'\nr1 m 0 1\ne2 o 0 m 0 1\n.ends{other}",
    }[place]
    return head + body + "r9 o 0 1\n.op\n.end\n", worth(python, scope, volts)


def constant_case(number):
    """A deck of one formula of numbers and parameters inside a source that follows the circuit, read at `o`."""
    draw = Draw(2_000_000 + number)
    small = [("-2", "2"), ("-0.5", "0.5"), ("3", "3"), ("1.5", "1.5"), ("40m", "0.04")]
    scope = {"p": -2.5, "q": 0.4, "w": -3.0, "k": 2.0}
    while True:
        inner = draw.fill(draw.one(FORMS), atoms_of(NAMES)) if draw.next() < 0.6 else draw.one(small + atoms_of(NAMES))
        form, n, m = draw.one(POWERS), draw.one(atoms_of(NAMES)), draw.one(small)
        written, size = (form[k].format(inner[k], n=n[k], m=m[k]) for k in range(2))
        if abs(worth(size, scope)) < 1e9:
            break
    source = (
        f"b1 o 0 v={written}\n", f"b1 o 0 v={{{written}}}\n", f"b1 o 0 v=({written})*v(one)\n", f"b1 0 o i={{{written}}}\n",
        f"x1 o s p={{p}}\n.subckt s o p=1\ne1 o 0 vol='{written}'\n.ends\n", f"x1 o one s\n.subckt s o i\ng1 0 o cur='({written})*v(i)'\n.ends\n",
    )[number % 6]
    return "t\n" + FUNCTIONS + "\n.param " + " ".join(f"{name}={{{value}}}" for name, value in scope.items()) + f"\nv1 one 0 1\n{source}r9 o 0 1\n.op\n.end\n"


# ---- decks ----


class Deck:
    """A deck as data: `text` writes it in the reader's language, `flat` as one circuit of numbers."""

    def __init__(self, number):
        self.draw = draw = Draw(1_000_000 + number)
        self.scope, self.params, self.bodies = [], [], []
        for name in NAMES[: 1 + draw.below(4)]:
            self.params.append((name, draw.formula(atoms_of(self.scope))))
            self.scope.append(name)
        # A stepped name is a number of its own; a branch that asks it turns with the step.
        self.step = [draw.one((0.5, 1.5, 3, -2)) + row for row in range(3)] if draw.next() < 0.3 else [None]
        if self.step[0] is not None:
            self.params[0] = (self.scope[0], (f"{self.step[0]:g}", f"{self.step[0]:g}"))
        # A branch asks a name of the deck that no body has one of its own for: the reader refuses another (docs/frontend/6-blocks.md).
        hidden = draw.some(NAMES, 0.7)
        asked = [name for name in self.scope if name not in hidden]
        for level in range(1 + draw.below(3)):
            ports = [f"a{port}" for port in range(1 + draw.below(4))]
            given = {name: draw.one(NUMBERS) for name in draw.some(hidden, 0.5)}
            own = []
            for name in draw.some(hidden, 0.4):
                if name not in given:
                    own.append((name, draw.formula(atoms_of([n for n in dict.fromkeys(self.scope + [*given]) if n != name and n not in dict(own)]))))
            names = list(dict.fromkeys(self.scope + [*given] + [name for name, _ in own]))
            self.bodies.append((ports, given, own, self.elements(names, ports, asked)))
        self.top = [("v1", "v", ["in", "0"], ("1.5", "1.5"))] + self.elements(self.scope, ["in"], asked)

    def elements(self, names, ports, asked=(), depth=0):
        """What stands in a body: an inner node each with its way to ground, what follows voltages, calls and a branch."""
        draw, atoms = self.draw, atoms_of(names)
        inner = [f"n{row}" for row in range(1 + draw.below(3))] if depth == 0 else []
        nodes, made = ports + inner, []
        ohms = lambda: draw.fill(("1+min(abs({0}),50)", "1+min(abs({0}),50)"), atoms)
        add = lambda kind, at, pair: made.append((f"{kind[-1]}{depth}{len(made)}", kind, at, pair))
        volts = lambda: draw.one([(f"v({a})", f"v('{a}')") for a in nodes] + ([(f"v({nodes[0]},{nodes[-1]})", f"v('{nodes[0]}','{nodes[-1]}')")] if len(nodes) > 1 else []))
        follows = lambda: draw.fill(draw.one(FOLLOWING), atoms, u=volts(), t=volts())
        for node in inner:
            add("r", [node, "0"], ohms())
            add("r", [node, draw.one(nodes)], ohms())
        for _ in range(1 + draw.below(3)):
            kind, node = draw.one(["r", "i", "g", "b", "cur g", "vol e", "ohms r"]), draw.one(nodes)
            if kind == "i":
                small = draw.formula(atoms)
                add(kind, ["0", node], (f"10m*tanh({small[0]})", f"0.01*tanh({small[1]})"))
            elif kind == "g":
                add(kind, [node, "0", draw.one(nodes), "0"], draw.fill(("0.01/(1+abs({0}))", "0.01/(1+abs({0}))"), atoms))
            elif kind == "vol e" and inner:
                # Its own node behind a resistor of the body.
                made.append((f"e{depth}{len(made)}", kind, [f"m{len(made)}", "0"], follows()))
                add("r", [f"m{len(made) - 1}", node], ohms())
            elif kind == "ohms r":
                one = volts()
                add(kind, [node, draw.one(inner or ["0"])], (f"10+{one[0]}**2", f"10+{one[1]}**2"))
            elif kind == "r":
                add(kind, [node, draw.one(nodes + ["0"])], ohms())
            else:
                add("cur g" if kind == "cur g" else "b", [node, draw.one(nodes + ["0"])], follows())
        for called, (its_ports, given, _, _) in enumerate(self.bodies if depth == 0 else []):
            if draw.next() < 0.75:
                sent = {name: draw.formula(atoms) for name in draw.some(given, 0.6)}
                made.append((f"x{len(made)}", "x", [draw.one(nodes + ["0"]) for _ in its_ports], (called, sent, draw.one((1, 1, 1, 2, 3)))))
        if depth == 0 and draw.next() < 0.6:
            spice, python = draw.formula(atoms_of(asked))
            made.append(("", "if", (f"{spice}>0.5", f"({python})>0.5"), [self.elements(names, nodes, depth=1) for _ in range(2)]))
        return made

    def text(self):
        """The deck as a user might have typed it."""
        draw, lines = self.draw, []

        def write(made):
            for name, kind, at, pair in made:
                if kind == "if":
                    lines.append(f".if ({at[0]})")
                    write(pair[0])
                    lines.append(".else")
                    write(pair[1])
                    lines.append(".endif")
                    continue
                if kind == "x":
                    called, sent, times = pair
                    value = f"s{called}" + (" params:" if sent and draw.next() < 0.3 else "") + "".join(f" {n}={f[0]}" if f in NUMBERS else f" {n}={{{f[0]}}}" for n, f in sent.items()) + (f" m={times}" if times > 1 else "")
                elif " " in kind:
                    value = f"{'r' if kind == 'ohms r' else kind[:3]}='{pair[0]}'"
                else:
                    value = ("i=" if kind == "b" else "") + (f"'{pair[0]}'" if draw.next() < 0.3 and kind != "b" else f"{{{pair[0]}}}")
                lines.append(" ".join([name, *at, value]))

        write(self.top)
        for row, (ports, given, own, made) in enumerate(self.bodies):
            lines.append(f".subckt s{row} {' '.join(ports)}" + "".join(f" {name}={pair[0]}" for name, pair in given.items()))
            lines += [f".param {name}={{{pair[0]}}}" for name, pair in own]
            write(made)
            lines.append(draw.one((".ends", f".ends s{row}")))
        # Definitions may stand behind their use, but not behind an `.if` that asks them.
        defined = FUNCTIONS.split("\n") + [f".param {name}={{{pair[0]}}}" for name, pair in self.params]
        lines = defined + lines if draw.next() < 0.5 or any(line.startswith(".if") for line in lines) else lines + defined
        lines += [f".step param {self.params[0][0]} list " + " ".join(f"{value:g}" for value in self.step)] if self.step[0] is not None else []
        return "\n".join(["drawn", *map(self.typed, lines), TIGHT, ".op", ".end", ""])

    def typed(self, line):
        """`line` with capitals, folds between its words, and remarks."""
        draw, words = self.draw, line.split(" ")
        out, depth = words[0], 0
        for word in words[1:]:
            fold = depth == 0 and draw.next() < 0.06
            depth += word.count("{") - word.count("}") + (word.count("'") % 2 if depth == 0 else -(word.count("'") % 2))
            out += (draw.one(("\n+ ", "\n+", "\n* a remark\n+ ")) if fold else " ") + word
        out = "".join(c.upper() if draw.next() < 0.08 else c for c in out)
        return out + (draw.one((" ; a remark", " $ a remark")) if draw.next() < 0.05 else "")

    def flat(self, step):
        """The circuit with `step` in the first parameter: its lines for ngspice, and its nodes as the reader names them."""
        scope, lines, nodes = {}, [], []
        for name, pair in self.params:
            scope[name] = step if step is not None and not scope else worth(pair[1], scope)

        def put(made, inside, names, path, times):
            node = lambda word: names[word] if word in names else names.setdefault(word, nodes.append(path + word) or path + word)
            for name, kind, at, pair in made:
                if kind == "if":
                    put(pair[0] if eval(at[1], {"__builtins__": {}, **VALUES}, dict(inside)) else pair[1], inside, names, path, times)  # noqa: S307
                    continue
                ends = [node(word).replace(".", "_") for word in at]
                label = f"{path}{name}".replace(".", "_")
                if kind == "x":
                    called, sent, more = pair
                    ports, given, own, body = self.bodies[called]
                    # A body sees its caller's names. What a call computes names the body's plain numbers first, given or
                    # default, then what the call computes before it, and then the caller's.
                    its = {**inside, **{n: worth(f[1], {}) for n, f in (given | {n: f for n, f in sent.items() if f in NUMBERS}).items() if sent.get(n, f) in NUMBERS}}
                    for n in given:
                        if sent.get(n, NUMBERS[0]) not in NUMBERS:
                            its[n] = worth(sent[n][1], its)
                    # Its own cards name each other in any order: here each names those drawn after it.
                    for n, f in reversed(own):
                        its[n] = worth(f[1], its)
                    put(body, its, {"0": "0", **{port: node(word) for port, word in zip(ports, at)}}, f"{path}{name}.", times * more)
                elif kind == "b" or " " in kind:
                    said = bracketed(ast.parse(pair[1], mode="eval").body, inside, lambda word: node(word).replace(".", "_"))
                    said = {"vol e": f"v={said}", "ohms r": f"i={times}*v({ends[0]},{ends[1]})/{said}"}.get(kind, f"i={times}*{said}")
                    lines.append(f"b{label} {ends[0]} {ends[1]} {said}")
                else:
                    value = worth(pair[1], inside)
                    lines.append(f"{kind}{label} {' '.join(ends)} {value / times if kind == 'r' else value if kind == 'v' else value * times!r}")

        put(self.top, scope, {"0": "0"}, "", 1)
        return "\n".join(["flat", *lines, TIGHT, ".op", ".end", ""]), nodes


def bracketed(tree, scope, node):
    """A formula of voltages as Python reads it, in brackets throughout, its names their numbers."""
    of = lambda part: bracketed(part, scope, node)
    match tree:
        case ast.Constant(value=value):
            return repr(float(value))
        case ast.Name(id=name):
            return f"({scope[name]!r})"
        case ast.UnaryOp(op=ast.USub(), operand=part):
            return f"(0-{of(part)})"
        case ast.BinOp(op=ast.Pow(), left=part, right=ast.Constant(value=2)):
            return f"({of(part)}*{of(part)})"
        case ast.BinOp(op=operator, left=left, right=right) if not isinstance(operator, ast.Pow):
            return f"({of(left)}{ {ast.Add: '+', ast.Sub: '-', ast.Mult: '*', ast.Div: '/'}[type(operator)]}{of(right)})"
        case ast.Call(func=ast.Name(id="v"), args=at):
            return f"v({','.join(node(word.value) for word in at)})"
        case ast.Call(func=ast.Name(id=name), args=parts) if name not in ("twice", "mix"):
            return f"{name}({','.join(map(of, parts))})"
    # Without a voltage in it a formula is a number.
    return repr(worth(ast.unparse(tree), scope))


# ---- transients ----

DEVICES = {
    "d": ("d{k} {a} {b} d1", ".model d1 d is=1e-14 cjo=1p tt=1n vj=0.8 m=0.4 rs=3"),
    "n": ("m{k} {a} {c} {b} 0 n1 w=5u l=0.5u ad=2p as=2p pd=6u ps=6u", ".model n1 nmos level=1 vto=0.7 kp=100u lambda=0.02 gamma=0.4 cgso=0.3n cgdo=0.3n tox=10n cj=0.5m cjsw=0.3n"),
    "p": ("m{k} {a} {c} {b} vp p1 w=5u l=0.5u ad=2p as=2p pd=6u ps=6u", ".model p1 pmos level=1 vto=-0.7 kp=40u lambda=0.02 gamma=0.4 cgso=0.3n cgdo=0.3n tox=10n cj=0.5m"),
    "m": ("m{k} {a} {c} {b} 0 n4 w=5u l=0.1u ad=2p as=2p pd=6u ps=6u", ".model n4 nmos level=54 version=4.8.2 toxe=2n vth0=0.4 u0=0.04"),
}


def transient_case(number):
    """The deck as typed and with fine steps, its nodes, and the times they are read at."""
    draw = Draw(3_000_000 + number)
    size = lambda low, high: 10 ** (low + (high - low) * draw.next())
    end = size(-8.3, -6.5)
    ohms, share = (lambda low, high: f"{size(low, high):.4g}"), (lambda low, high: f"{end * (low + (high - low) * draw.next()):.4g}")
    volts = lambda: f"{3 * (2 * draw.next() - 1):.3g}"

    def source():
        kind = draw.one(("pulse", "pulse", "sin", "exp", "pwl"))
        if kind == "pulse":
            rise, fall, width = (end * share_of for share_of in (draw.one((1e-5, 1e-3, 0.02, 0.1)), draw.one((1e-5, 1e-3, 0.02, 0.1)), 0.02 + 0.4 * draw.next()))
            return f"pulse({volts()} {volts()} {draw.one(('0', share(0, 0.4)))} {rise:.4g} {fall:.4g} {width:.4g} {(rise + fall + width) * (1.05 + 2 * draw.next()):.4g})"
        if kind == "sin":
            return f"sin({volts()} {volts()} {(0.5 + 11 * draw.next()) / end:.4g} {draw.one(('0', share(0, 0.3)))} {draw.one(('0', f'{3 / end:.4g}'))} {draw.one(('0', '30', '215'))})"
        if kind == "exp":
            return f"exp({volts()} {volts()} {share(0, 0.3)} {share(0.005, 0.2)} {share(0.4, 0.8)} {share(0.005, 0.2)})"
        times = sorted({share(0.01, 1) for _ in range(1 + draw.below(7))}, key=float)
        return f"pwl(0 {volts()} " + " ".join(f"{time} {volts()}" for time in times) + ")"

    nodes = [f"n{k}" for k in range(1, 3 + draw.below(4))]
    lines, cards = [f"v1 s1 0 {source()}", f"rs1 s1 n1 {ohms(1.5, 3.5)}"], {}
    if draw.next() < 0.5:
        lines += [f"v2 s2 0 {source()}", f"rs2 s2 {nodes[-1]} {ohms(1.5, 3.5)}"]
    for k, node in enumerate(nodes):
        lines += [f"rg{k} {node} 0 {ohms(3, 5)}"] + ([f"rn{k} {nodes[k - 1]} {node} {ohms(2, 4)}"] if k else [])
        lines += [f"cg{k} {node} 0 {end * size(-6.5, -3.5):.4g}"] if draw.next() < 0.8 else []
    for k in range(1 + draw.below(5)):
        a, b, c = draw.one(nodes), draw.one(nodes + ["0"]), draw.one(nodes)
        kind = draw.one("rclkegfddnpmm")
        if a == b and kind != "k":
            continue
        if kind in DEVICES:
            line, cards[kind] = DEVICES[kind]
            lines += ["vp vp 0 3"] if kind == "p" and "vp vp 0 3" not in lines else []
            lines.append(line.format(k=k, a=a, b=b, c=c))
        elif kind == "k":
            lines += [f"la{k} {a} ma{k} {end * size(0.5, 3):.4g}", f"ra{k} ma{k} 0 {ohms(1, 3)}", f"lb{k} {c} mb{k} {end * size(0.5, 3):.4g}", f"rb{k} mb{k} 0 {ohms(1, 3)}"]
            lines.append(f"k{k} la{k} lb{k} {draw.one(('0.3', '0.9', '0.999', '1', '-0.8'))}")
        else:
            lines += {
                "r": [f"r{k} {a} {b} {ohms(2, 5)}"], "c": [f"c{k} {a} {b} {end * size(-6.5, -3.5):.4g}"], "l": [f"l{k} {a} m{k} {end * size(0.5, 3):.4g}", f"rl{k} m{k} {b} {ohms(1, 3)}"],
                "e": [f"e{k} o{k} 0 {a} {b} {volts()}", f"ro{k} o{k} {c} {ohms(4, 5)}"], "g": [f"g{k} {c} 0 {a} {b} {1e-5 * float(volts()):.4g}"], "f": [f"f{k} {c} 0 v1 {0.15 * float(volts()):.4g}"],
            }[kind]
    head = "\n".join(["drawn", *lines, *cards.values()])
    typed = f"{head}\n.tran {end / draw.one((50, 100, 200)):.4g} {end:.6g}\n.end\n"
    fine = f"{head}\n.options reltol=1e-5 vntol=1e-8 abstol=1e-13\n.tran {end / 200:.4g} {end:.6g} 0 {end / 1000:.4g}\n.end\n"
    return typed, fine, nodes, [end * (k + 0.5) / TIMES for k in range(TIMES)]


def at_times(told, nodes, times):
    """The nodes' volts at `times`, on straight lines between the points of a run."""
    names = told[0][0]
    columns, rows, out, k = [names.index(f"v({node})") for node in nodes], [row for _, row in told], [], 0
    for time in times:
        while k + 2 < len(rows) and rows[k + 1][0] < time:
            k += 1
        a, b = rows[k], rows[k + 1]
        part = (time - a[0]) / (b[0] - a[0])
        out.append([a[column] + part * (b[column] - a[column]) for column in columns])
    return out


def on_the_wave(told, fine):
    """The run `told` with the volts of `fine` between its points, and its own error at them carried along straight lines."""
    nodes = [name[2:-1] for name in told[0][0] if name.startswith("v(")]
    given, wave, k, rows = [row[0] for _, row in told], [row[0] for _, row in fine], 0, []
    off = [[a - b for a, b in zip(*pair)] for pair in zip(at_times(told, nodes, given), at_times(fine, nodes, given))]
    for time, due in zip(wave, at_times(fine, nodes, wave)):
        while k + 2 < len(given) and given[k + 1] < time:
            k += 1
        part = (time - given[k]) / (given[k + 1] - given[k])
        rows.append((["time"] + [f"v({node})" for node in nodes], [time] + [volt + a + part * (b - a) for volt, a, b in zip(due, off[k], off[k + 1])]))
    return rows


def apart(found, due):
    """The largest distance of two runs at their times, a share of the node's swing."""
    return max(max(abs(a - b) for a, b in zip(mine, theirs)) / max(1e-3, max(theirs) - min(theirs)) for mine, theirs in zip(zip(*found), zip(*due)))


# ---- running ----


def ask(command, deck, folder):
    """The plots of `deck`, or what the program said instead."""
    path, raw = os.path.join(folder, "deck.sp"), os.path.join(folder, "raw")
    open(path, "w").write(deck)
    if os.path.exists(raw):
        os.remove(raw)
    try:
        done = subprocess.run([word.format(deck=path, raw=raw) for word in command], capture_output=True, text=True, errors="replace", timeout=60, cwd=folder)
    except subprocess.TimeoutExpired:
        return "it did not end in 60 s"
    told = (done.stderr + done.stdout).replace(folder + "/", "")
    if done.returncode < 0:
        return f"it died of signal {-done.returncode}"
    if done.returncode or not os.path.exists(raw) or "NOT COMPLETE" in told:
        return told.strip()[-300:] or f"it ended with {done.returncode}"
    return [(names, [table.at(row, column).real for column in range(len(names))]) for _, names, table in plots_of(open(raw, "rb").read()) for row in range(len(table))]


def volts_of(plot, nodes):
    names, row = plot
    found = dict(zip(names, row))
    return [found.get(f"v({node})", found.get(node, math.nan)) for node in nodes]


def judge_formula(mine, number):
    deck, value = formula_case(number)
    with tempfile.TemporaryDirectory() as folder:
        told = ask(mine, deck, folder)
    if isinstance(told, str):
        return f"formula {number}: {told}\n{deck}"
    got = volts_of(told[0], ["o"])[0]
    return "" if abs(got - value) <= 1e-9 * max(1, abs(value)) else f"formula {number}: {got!r}, by Python {value!r}\n{deck}"


def wanted_of(theirs, kept, key, text, flats, folder):
    """ngspice's answers to `flats`, decks with their nodes, asked or kept under `key`: the row of the record and the answers, or why there are none."""
    mark = f"{zlib.crc32((text + ''.join(deck for deck, _ in flats)).encode()):08x}"
    if theirs:
        told = [ask(theirs, deck, folder) for deck, _ in flats]
        if any(isinstance(one, str) for one in told):
            return None, f"no answer of ngspice's: {next(one for one in told if isinstance(one, str))}\n{flats[0][0]}"
        points = [volts_of(one[0], [node.replace(".", "_") for node in nodes]) for one, (_, nodes) in zip(told, flats)]
    else:
        if key not in kept or kept[key][0] != mark:
            return None, "the record is of another deck: write it anew with ngspice= and out="
        points = kept[key][1]
    return f"{key}\t{mark}\t" + "\t".join(" ".join(f"{value:.9g}" for value in one) for one in points), points


def judge_constant(mine, theirs, kept, number):
    text = constant_case(number)
    with tempfile.TemporaryDirectory() as folder:
        row, wanted = wanted_of(theirs, kept, f"c{number}", text, [(text, ["o"])], folder)
        got = ask(mine, text, folder)
    if row is None or isinstance(got, str):
        return row, f"constant {number}: {wanted if row is None else got}\n{text}"
    found, due = volts_of(got[0], ["o"])[0], wanted[0][0]
    return row, "" if abs(found - due) <= NEAR * max(1e-3, abs(due)) else f"constant {number}: {found:.9g}, ngspice's {due:.9g}\n{text}"


def judge_deck(mine, theirs, kept, number):
    """The deck's row of the record, and its fault."""
    drawn = Deck(number)
    text, flats = drawn.text(), [drawn.flat(step) for step in drawn.step]
    with tempfile.TemporaryDirectory() as folder:
        row, wanted = wanted_of(theirs, kept, str(number), text, flats, folder)
        got = ask(mine, text, folder)
    if row is None or isinstance(got, str):
        return row, f"deck {number}: {wanted if row is None else got}\n{text}"
    if len(got) != len(wanted):
        return row, f"deck {number}: {len(got)} points for {len(wanted)}\n{text}"
    for point, want, (_, nodes), step in zip(got, wanted, flats, drawn.step):
        found, size = volts_of(point, nodes), max(1e-3, *map(abs, want))
        for node, a, b in zip(nodes, found, want):
            if not abs(a - b) <= NEAR * size:
                return row, f"deck {number}: v({node}) is {a:.9g}, ngspice's {b:.9g}{'' if step is None else f', at the step {step:g}'}\n{text}"
    return row, ""


def judge_transient(mine, theirs, kept, number):
    """The transient's row of the record, and its fault. A circuit ngspice does not take to its end, as an amplifier of its own noise, is none's."""
    typed, fine, nodes, times = transient_case(number)
    key, mark = f"t{number}", f"{zlib.crc32((typed + fine).encode()):08x}"
    with tempfile.TemporaryDirectory() as folder:
        if theirs:
            told = [ask(theirs, deck, folder) for deck in (fine, typed)]
            whole = all(not isinstance(one, str) and one[-1][1][0] > 0.999 * times[-1] and all(abs(volt) < 1e3 for _, row in one for volt in row[1:]) for one in told)
            due, coarse = (at_times(one, nodes, times) for one in told) if whole else ([], [])
            points = [[apart(coarse, due)], *due] if whole else []
        elif key not in kept or kept[key][0] != mark:
            return None, f"transient {number}: the record is of another deck: write it anew with ngspice= and out="
        else:
            points = kept[key][1]
        row = "\t".join([key, mark, *(" ".join(f"{value:.9g}" for value in point) for point in points)])
        if not points:
            return row, ""
        ours = [ask(mine, deck, folder) for deck in (fine, typed)]
    for one, deck, near in zip(ours, (fine, typed), (FINE_NEAR, max(TYPED_NEAR, 3 * points[0][0]))):
        off = None if isinstance(one, str) else apart(at_times(one if deck is fine else on_the_wave(one, ours[0]), nodes, times), points[1:])
        if off is not None and deck is typed and (line := apart(at_times(one, nodes, times), points[1:])) > near:
            BY_LINES.append((number, f"transient {number}: {line:.2g} of a swing from ngspice along the lines between its points, {off:.2g} at the points, {near:.2g} at most"))
        if off is None or not off <= near:
            return row, f"transient {number}: {one if off is None else f'{off:.2g} of a swing from ngspice, {near:.2g} at most'}\n{deck}"
    return row, ""


def main():
    words = dict(word.split("=", 1) for word in sys.argv[2:])
    first, count, theirs = int(words.get("first", 0)), int(words.get("count", COUNT)), words.get("ngspice")
    mine = [os.path.abspath(sys.argv[1]), "{deck}", "out={raw}", "format=raw", "threads=1"]
    kept = {}
    if not theirs:
        for line in open(KNOWN):
            number, mark, *points = line.rstrip("\n").split("\t")
            kept[number] = mark, [[float(value) for value in point.split()] for point in points]
    numbers = range(first, first + count)
    theirs = theirs and [theirs, "-b", "-r", "{raw}", "{deck}"]
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        judged = [(None, fault) for fault in pool.map(lambda number: judge_formula(mine, number), numbers)]
        for judge in (judge_constant, judge_deck):
            judged += pool.map(lambda number, judge=judge: judge(mine, theirs, kept, number), numbers)
        judged += pool.map(lambda number: judge_transient(mine, theirs, kept, number), numbers[:TRANSIENTS] if count == COUNT else numbers)
    faults = [fault for _, fault in judged if fault]
    if "out" in words:
        open(words["out"], "w").write("".join(f"{row}\n" for row, _ in judged if row))
    print("\n".join([line for _, line in sorted(BY_LINES)] + faults + [f"{count} formulas, {count} constants, {count} decks and {min(count, TRANSIENTS) if count == COUNT else count} transients drawn, {len(faults)} faults, {len(BY_LINES)} over along the lines"]))
    return 1 if faults else 0


if __name__ == "__main__":
    sys.exit(main())
