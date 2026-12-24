#!/usr/bin/env python3
"""Which forms the values that follow a voltage or a current really have: the behavioural elements of a corpus of decks
and of process kits, each expression parsed, its deck's own functions put in, and sorted by what an engine needs for it.

Usage: python3 -I forms.py decks <corpus/tests/netlist> [<verdicts.tsv>]    every deck; with verdicts, the refused ones apart
       python3 -I forms.py kit <kit> <kits-*.tsv>                          the subcircuits of the devices refused there
Prints a table per question. A form counts once a deck or device however often it stands in it; `expressions` counts each
different one once, numbers and names aside. An expression this script cannot parse is counted and shown, never dropped.
"""
import collections
import pathlib
import re
import sys

MATH = {"exp", "ln", "log", "log10", "sqrt", "sin", "cos", "tan", "atan", "arctan", "asin", "acos", "sinh", "cosh", "tanh", "atan2", "pow", "pwr", "db", "asinh", "acosh", "atanh", "hypot"}
PIECES = {"abs", "min", "max", "sgn", "sign", "u", "uramp", "limit", "if", "ternary_fcn", "int", "nint", "floor", "ceil", "buf", "inv", "stp", "u2", "eq0", "ne0", "gt0", "lt0", "ge0", "le0"}
TABLES = {"pwl", "table", "pwlx", "spline"}
MEMORY = {"ddt", "idt", "sdt", "idtmod", "ddx", "delay", "absdelay", "hertz", "laplace"}
RANDOM = {"agauss", "gauss", "aunif", "unif", "rand", "white", "rnd"}
TOKEN = re.compile(r"\s*(?:(\d+\.?\d*(?:e[+-]?\d+)?[a-z]*|\.\d+(?:e[+-]?\d+)?[a-z]*)|([a-z_][\w.#$]*)|(\*\*|&&|\|\||[<>=!]=|[-+*/^%<>?:!()&|,=~]))", re.I)


class Unread(Exception):
    pass


class Value:
    """What an expression is of its controls: its degree where it is a polynomial, else None; what it uses; what controls it."""

    def __init__(self, degree=0, uses=(), controls=()):
        self.degree, self.uses, self.controls = degree, frozenset(uses), frozenset(controls)

    def fixed(self):
        return self.degree == 0 and not self.uses and not self.controls

    def join(self, *others, degree, uses=()):
        every = (self, *others)
        return Value(degree, frozenset(uses).union(*(v.uses for v in every)), frozenset().union(*(v.controls for v in every)))


class Parser:
    def __init__(self, text, functions, given=None, depth=0):
        self.tokens, at = [], 0
        text = text.strip()
        while at < len(text):
            found = TOKEN.match(text, at)
            if not found:
                if text[at:].strip(" \t'\"{}[]") == "":
                    break
                if text[at] in " \t'\"{}[]":
                    at += 1
                    continue
                raise Unread(text[at:at + 20])
            self.tokens.append(("n", found[1]) if found[1] else ("w", found[2].lower()) if found[2] else ("o", found[3]))
            at = found.end()
        self.at, self.functions, self.given, self.depth = 0, functions, given or {}, depth

    def peek(self):
        return self.tokens[self.at] if self.at < len(self.tokens) else ("e", "")

    def take(self, symbol):
        if self.peek() == ("o", symbol):
            self.at += 1
            return True
        return False

    def whole(self):
        value = self.choice()
        if self.peek()[0] != "e":
            raise Unread(f"goes on at {self.peek()[1]}")
        return value

    def choice(self):
        value = self.binary(0)
        if self.take("?"):
            one = self.choice()
            if not self.take(":"):
                raise Unread("a ? without its :")
            two = self.choice()
            return one.join(two, degree=max(one.degree or 0, two.degree or 0)) if value.fixed() else value.join(one, two, degree=None, uses=["choice"])
        return value

    LEVELS = [["||", "|"], ["&&", "&"], ["==", "!=", "<", ">", "<=", ">=", "="], ["+", "-"], ["*", "/", "%"]]

    def binary(self, level):
        if level == len(self.LEVELS):
            return self.power()
        value = self.binary(level + 1)
        while self.peek()[0] == "o" and self.peek()[1] in self.LEVELS[level]:
            symbol = self.peek()[1]
            self.at += 1
            other = self.binary(level + 1)
            if value.fixed() and other.fixed():
                continue
            if level <= 2:
                value = value.join(other, degree=None, uses=["comparison"])
            elif symbol in "+-":
                value = value.join(other, degree=None if None in (value.degree, other.degree) else max(value.degree, other.degree))
            elif symbol == "*":
                value = value.join(other, degree=None if None in (value.degree, other.degree) else value.degree + other.degree)
            elif symbol == "/" and other.fixed():
                pass
            else:
                value = value.join(other, degree=None, uses=["quotient"])
        return value

    def power(self):
        value = self.sign()
        while self.peek() in (("o", "^"), ("o", "**")):
            self.at += 1
            number = self.peek()[1] if self.peek()[0] == "n" else ""
            other = self.sign()
            if value.fixed() and other.fixed():
                continue
            whole = re.fullmatch(r"\d+(\.0*)?", number)
            value = value.join(other, degree=value.degree * int(float(number)) if whole and value.degree is not None else None, uses=[] if whole else ["math"])
        return value

    def sign(self):
        if self.peek()[0] == "o" and self.peek()[1] in "+-!~":
            self.at += 1
            return self.sign()
        return self.leaf()

    def leaf(self):
        kind, word = self.peek()
        self.at += 1
        if kind == "n":
            return Value()
        if (kind, word) == ("o", "("):
            value = self.choice()
            if not self.take(")"):
                raise Unread("a ( without its )")
            return value
        if kind != "w":
            raise Unread(f"no value at '{word}'")
        if self.peek() != ("o", "("):
            if word in self.given:
                return self.given[word]
            return Value(None if word in ("time", "hertz", "freq") else 0, {"time": ["time"], "temper": ["temperature"], "temp": ["temperature"], "hertz": ["memory"], "freq": ["memory"]}.get(word, []))
        if word in ("v", "i") and word not in self.functions:
            self.at += 1
            nodes = []
            while not self.take(")"):
                if self.peek()[0] == "e":
                    raise Unread("a probe without its )")
                if not self.take(","):
                    nodes.append(self.peek()[1])
                    self.at += 1
            return Value(1, controls=[(word, *nodes)])
        self.at += 1
        arguments = []
        while not self.take(")"):
            arguments.append(self.choice())
            if not self.take(",") and self.peek() != ("o", ")"):
                raise Unread(f"{word}( goes on at '{self.peek()[1]}'")
        if word in self.functions:
            names, body = self.functions[word]
            if self.depth > 20 or len(names) != len(arguments):
                raise Unread(f"{word} called with {len(arguments)}")
            return Parser(body, self.functions, dict(zip(names, arguments)), self.depth + 1).whole()
        known = next((name for name, words in (("math", MATH), ("pieces", PIECES), ("table", TABLES), ("memory", MEMORY), ("random", RANDOM)) if word in words), None)
        if known is None:
            raise Unread(f"function {word}")
        if known == "random" or all(argument.fixed() for argument in arguments):
            return Value(0, ["random"] if known == "random" else [])
        return arguments[0].join(*arguments[1:], degree=None, uses=[known])


def cards(text):
    """The cards of a file: continuations joined, comments out."""
    found = []
    for line in text.splitlines():
        line = re.split(r"\s;|;|\s\$\s", line, maxsplit=1)[0].rstrip()
        if not line.strip() or line.lstrip()[0] == "*":
            continue
        if line.lstrip()[0] == "+" and found:
            found[-1] += " " + line.lstrip()[1:]
        else:
            found.append(line.strip())
    return found


def functions_of(lines):
    made = {}
    for line in lines:
        if found := re.match(r"\.func\s+([\w.]+)\s*\(([^)]*)\)\s*=?\s*(.*)", line, re.I):
            made[found[1].lower()] = ([name.strip().lower() for name in found[2].split(",") if name.strip()], found[3])
    return made


def behavioural(line):
    """(element letter, kind, expression) of an element whose value follows the circuit, or None."""
    letter = line[0].lower()
    if letter not in "begfhrclvi":
        return None
    low = line.lower()
    rest = " ".join(low.split()[3:])
    if letter in "egfh":
        if found := re.search(r"\bpoly\s*\(\s*(\d+)\s*\)", low):
            return letter, "poly", found[1]
        if re.search(r"\b(laplace|freq)\b", low):
            return letter, "laplace", ""
        if found := re.search(r"\btable\s*=?\s*(\{[^}]*\}|'[^']*'|\([^)]*\)|[^=]*)", low):
            return letter, "table", found[1]
    if letter == "b":
        found = re.search(r"\b(?:v|i|r|q)\s*=\s*(.*)", low)
        return (letter, "value", trimmed(found[1])) if found else (letter, "unread", low)
    if found := re.search(r"\b(?:value|vol|cur|r|c|l|q|v|i)\s*=\s*([{'\"].*)", rest):
        return (letter, "value", trimmed(found[1])) if letter in "egfh" or follows(found[1]) else None
    return (letter, "value", trimmed(rest)) if follows(rest) else None


def follows(text):
    return re.search(r"(?<![\w.])[vi]\s*\(", text) or re.search(r"\btime\b", text)


def trimmed(text):
    """The first enclosed expression, or all up to the next key."""
    text = text.strip()
    if text[:1] in "{'\"":
        close = {"{": "}"}.get(text[0], text[0])
        depth = 0
        for at, byte in enumerate(text):
            depth += (byte == "{") - (byte == "}") if text[0] == "{" else 0
            if at > 0 and byte == close and depth == 0:
                # `{g}*v(a)+1` goes on after its brace.
                if text[at + 1:].lstrip()[:1] in tuple("+-*/^?<>=&|"):
                    break
                return text[1:at]
    return re.split(r"\s+(?:tc1|tc2|tc|m|noisy|temp|dtemp|ic|reciprocity\w*)\s*=", text)[0]


def form(value, own):
    """The least an engine needs for `value`; `own`: whether it follows its element's own two nodes alone."""
    if "memory" in value.uses:
        return "memory: ddt, idt, delay, frequency"
    if not value.controls:
        return "of time or temperature alone" if value.uses else "a constant"
    many = len(value.controls)
    if "table" in value.uses:
        return "a table"
    if value.uses & {"choice", "comparison", "pieces"}:
        return "pieces: ?:, comparisons, min, max, abs"
    if value.degree is None or value.uses & {"math", "quotient"}:
        return "smooth: quotients, exp, sqrt, tanh"
    if value.degree == 1:
        return "linear"
    return f"polynomial of {'one' if many == 1 else 'several'}"


def study(texts):
    """Per name of `texts` ({name: (lines, functions)}) its expressions; what could not be read."""
    rows, unread = [], []
    for name, (lines, functions) in texts.items():
        for line in lines:
            found = behavioural(line)
            if found is None:
                continue
            letter, kind, text = found
            if kind == "poly":
                rows.append((name, letter, f"POLY({text}) of SPICE2", Value(None, controls=[("v", str(k)) for k in range(int(text))]), line))
                continue
            if kind == "laplace":
                rows.append((name, letter, "memory: ddt, idt, delay, frequency", Value(None, ["memory"]), line))
                continue
            try:
                value = Parser(text, functions).whole()
            except (Unread, RecursionError) as error:
                unread.append((name, str(error), line))
                continue
            nodes = [node.lower() for node in line.split()[1:3]]
            own = bool(value.controls) and all(c[0] == "v" and {*c[1:]} <= {*nodes} for c in value.controls)
            rows.append((name, letter, "a table" if kind == "table" else form(value, own), value, line))
            if own:
                rows[-1] = (*rows[-1][:3], Value(value.degree, value.uses | {"own"}, value.controls), line)
    return rows, unread


def report(title, rows, unread, total):
    def shape(line):
        return re.sub(r"\d+\.?\d*(e[+-]?\d+)?[a-z]*", "N", " ".join(line.lower().split()[3:]))

    def one(line, most=110):
        line = " ".join(line.split())
        return line if len(line) <= most else line[:most] + " ..."

    print(f"\n## {title}\n\n{len({r[0] for r in rows} | {u[0] for u in unread})} of {total} have one; {len(rows)} elements, {len({shape(r[4]) for r in rows})} different expressions\n")
    for head, key in (("form", lambda r: [r[2]]), ("element", lambda r: [r[1].upper()]), ("uses", uses_of)):
        table = collections.defaultdict(list)
        for row in rows:
            for name in key(row):
                table[name].append(row)
        print(f"| {head} | decks or devices | different | shortest example |\n|---|---|---|---|")
        for name, found in sorted(table.items(), key=lambda item: -len({r[0] for r in item[1]})):
            example = min(found, key=lambda r: len(r[4]))
            print(f"| {name} | {len({r[0] for r in found})} | {len({shape(r[4]) for r in found})} | `{one(example[4]).replace('|', '¦')}` ({example[0]}) |")
        print()
    # What a deck needs is the hardest of its forms.
    order = ["a constant", "linear", "of time or temperature alone", "polynomial of one", "polynomial of several", "smooth: quotients, exp, sqrt, tanh", "pieces: ?:, comparisons, min, max, abs", "a table", "memory: ddt, idt, delay, frequency"]
    hardest = collections.Counter()
    for name in {r[0] for r in rows}:
        forms = [order[4] if r[2].startswith("POLY") else r[2] for r in rows if r[0] == name]
        hardest[max(forms, key=order.index)] += 1
    print("| served once the engine has, in this order | more | altogether |\n|---|---|---|")
    done = 0
    for name in order:
        if hardest[name]:
            done += hardest[name]
            print(f"| {name} | {hardest[name]} | {done} |")
    for name, why, line in unread:
        print(f"\nnot parsed: {name}: {why}: `{one(line)}`")


def uses_of(row):
    value = row[3]
    names = {"math": "exp, sqrt, pow, tanh ...", "quotient": "a quotient of voltages", "choice": "?: or if", "comparison": "a comparison", "pieces": "min, max, abs, limit, u", "table": "a table", "time": "time", "temperature": "temperature", "memory": "ddt, idt, delay, frequency", "random": "a random draw"}
    found = [names[use] for use in value.uses if use in names]
    found += ["its own two nodes alone"] if "own" in value.uses else ["other nodes"] if value.controls else []
    found += ["a current"] if any(c[0] == "i" for c in value.controls) else []
    count = len(value.controls)
    return found + ([f"{count if count < 4 else '4 or more'} control{'s' if count > 1 else ''}"] if count else [])


# What this script says of these is what a reader of them would.
CHECKS = {
    "b1 a 0 v={g}*v(b)+1": "linear", "b1 a 0 v=v(b)*v(c)": "polynomial of several", "r1 a 0 r='1+k*v(a,0)**2'": "polynomial of one",
    "r1 a 0 '2*abs(v(a))'": "pieces: ?:, comparisons, min, max, abs", "b1 a 0 i=v(b)/(1+v(b))": "smooth: quotients, exp, sqrt, tanh",
    "b1 a 0 v=time*2": "of time or temperature alone", "b1 a 0 v=ddt(v(b))": "memory: ddt, idt, delay, frequency",
    "b1 a 0 v=v(b)>1 ? 1 : 0": "pieces: ?:, comparisons, min, max, abs", "e1 a 0 value={sq(v(b))}": "polynomial of one", "b1 a 0 v={g}": "a constant",
}


def main():
    for line, wanted in CHECKS.items():
        rows, unread = study({"check": ([line], {"sq": (["x"], "x*x")})})
        assert not unread and rows[0][2] == wanted, (line, wanted, rows, unread)
    what, root = sys.argv[1], pathlib.Path(sys.argv[2]).expanduser()
    if what == "decks":
        texts = {}
        for path in sorted(root.rglob("*.sp")):
            lines = cards(path.read_text(errors="replace"))
            texts[str(path.relative_to(root))] = (lines[1:], functions_of(lines))
        report("every deck", *study(texts), len(texts))
        if len(sys.argv) > 3:
            refused = {deck for verdict, deck, *_ in (line.rstrip("\n").split("\t") for line in open(sys.argv[3])) if verdict == "refused"}
            kept = {name: text for name, text in texts.items() if name in refused}
            report("the refused decks", *study(kept), len(kept))
        return
    bodies, every = {}, []
    folders = [root / "libs.tech/combined", root / "libs.tech/ngspice", root / "libs.ref/sky130_fd_pr/spice"]
    for path in (p for folder in folders if folder.exists() for p in sorted(folder.rglob("*")) if p.suffix in (".spice", ".ngspice")):
        open_bodies = []
        for line in cards(path.read_text(errors="replace")):
            word = line.split()[0].lower()
            if word == ".subckt":
                open_bodies.append((line.split()[1].lower(), []))
            elif word == ".ends" and open_bodies:
                name, body = open_bodies.pop()
                bodies.setdefault(name, body)
            elif open_bodies:
                open_bodies[-1][1].append(line)
        every += [line for line in cards(path.read_text(errors="replace")) if line.lower().startswith(".func")]
    devices = [line.split("\t")[1] for line in open(sys.argv[3]) if line.split("\t")[0] in ("refused", "neither")]
    functions, texts = functions_of(every), {}
    for device in devices:
        lines, reach = [], [device.lower()]
        for name in reach:
            for line in bodies.get(name, []):
                lines.append(line)
                if line[0].lower() == "x":
                    called = [w for w in line.lower().split() if "=" not in w and w in bodies]
                    reach += [w for w in called if w not in reach]
        texts[device] = (lines, functions)
        if not lines:
            print(f"no subcircuit {device}", file=sys.stderr)
    report(f"{root.name}, the devices refused", *study(texts), len(texts))


if __name__ == "__main__":
    main()
