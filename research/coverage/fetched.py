"""The circuits fetch.sh brought, read as data into a Deck: a small reader of SPICE netlists, enough for these files.
Elements M Q D R C L V I E G K X, .model, .subckt, .ic, .nodeset and one analysis; anything else is an error by name."""
import bz2
import os
import re

from deck import Deck

ROOT = os.path.join(os.environ.get("COVERAGE", "/home/omare/Documents/Projects/Ongoing/spice-work/coverage"), "fetched")
SCALE = {"t": 1e12, "g": 1e9, "meg": 1e6, "k": 1e3, "mil": 25.4e-6, "m": 1e-3, "u": 1e-6, "n": 1e-9, "p": 1e-12, "f": 1e-15}
LEVELS = {1: "mos1", 2: "mos2", 3: "mos3"}
# The state `off` picks for a latch, which the core has no word for: ngspice's own operating point of the original.
STATE = {"todd3": [("3", 5.0), ("4", 0.0), ("5", 0.0)]}
# Parameters of a card that ngspice reads and that are no number of the model's equations.
NOT_EQUATIONS = {"level", "tnom", "utra", "acm", "capop", "lref", "wref"}


def number(text):
    m = re.fullmatch(r"([-+]?(?:\d+\.?\d*|\.\d+)(?:[ed][-+]?\d+)?)([a-z]*)", text.lower())
    if not m:
        raise ValueError(f"no number: {text}")
    value = float(m[1].replace("d", "e"))
    for suffix in ("meg", "mil"):
        if m[2].startswith(suffix):
            return value * SCALE[suffix]
    return value * SCALE.get(m[2][:1], 1.0)


def lines_of(path):
    """Logical lines, lower case, comments out and continuations joined; the title stays out."""
    opened = bz2.open(path, "rt", errors="replace") if path.endswith(".bz2") else open(path, errors="replace")
    with opened as file:
        file.readline()
        held = None
        for line in file:
            line = line.split("$ ")[0].split(";")[0].rstrip().lower()
            if not line.strip() or line.lstrip().startswith("*"):
                continue
            if line.lstrip().startswith("+"):
                held += " " + line.lstrip()[1:]
                continue
            if held:
                yield held
            held = line.strip()
        if held:
            yield held


def words(line):
    return re.sub(r"\s*=\s*", "=", re.sub(r"[(),]", " ", line)).split()


def shape_of(fields):
    """A source's fields after its nodes: its shape, and its small-signal size."""
    ac = None
    if "ac" in fields:
        at = fields.index("ac")
        ac, fields = number(fields[at + 1]) if at + 1 < len(fields) and fields[at + 1][0] in "0123456789.+-" else 1.0, fields[:at]
    for word in ("pulse", "sin", "pwl", "exp"):
        if word in fields:
            values = [number(v) for v in fields[fields.index(word) + 1:]]
            if word == "pwl":
                corners = [(t, v) for t, v in zip(values[::2], values[1::2])]
                return ("pwl", corners), ac
            if word == "pulse":
                values += [0.0, 1e-12, 1e-12, 1.0, 0.0][len(values) - 2:]
                values[3], values[4] = max(values[3], 1e-12), max(values[4], 1e-12)
            return (word, *values), ac
    plain = [f for f in fields if f != "dc"]
    return ("dc", number(plain[0]) if plain else 0.0), ac


def read(path, title):
    d, subckts, inside, models = Deck(title), {}, None, {}
    top = []
    for line in lines_of(path):
        fields = words(line)
        if fields[0] == ".subckt":
            inside = subckts[fields[1]] = (fields[2:], [])
        elif fields[0] in (".ends", ".eom"):
            inside = None
        elif fields[0] == ".model":
            models[fields[1]] = (fields[2], dict(f.split("=") for f in fields[3:] if "=" in f))
        elif inside is not None:
            inside[1].append(fields)
        else:
            top.append(fields)
    for name, (what, given) in models.items():
        values = {k: number(v) for k, v in given.items()}
        if what in ("nmos", "pmos"):
            kind = LEVELS[int(values.get("level", 1))]
        else:
            kind = {"npn": "gummel_poon", "pnp": "gummel_poon", "d": "diode", "njf": "jfet", "pjf": "jfet"}[what]
        kept = {k: v for k, v in values.items() if k not in NOT_EQUATIONS}
        if kind != "diode":
            kept["type"] = -1.0 if what in ("pmos", "pnp", "pjf") else 1.0
        d.model(name, kind, **kept)

    def expand(items, rename, prefix):
        for fields in items:
            head = fields[0]
            at = lambda k: rename(fields[k])
            if head[0] == ".":
                if not prefix:
                    control(fields)
            elif head[0] == "x":
                ports, body = subckts[fields[-1]]
                bound = dict(zip(ports, (rename(n) for n in fields[1:-1])))
                own = f"{prefix}{head}_"
                expand(body, lambda n, bound=bound, own=own: bound.get(n) or ("0" if n in ("0", "gnd") else own + n), own)
            elif head[0] in "rcl":
                {"r": d.r, "c": d.c, "l": d.l}[head[0]](at(1), at(2), number(fields[3]), *([prefix + head[1:]] if head[0] == "l" else []))
            elif head[0] in "vi":
                shape, ac = shape_of(fields[3:])
                d.v(prefix + head, at(1), at(2), shape, ac) if head[0] == "v" else d.i(prefix + head, at(1), at(2), shape)
            elif head[0] in "eg":
                (d.e if head[0] == "e" else d.g)(at(1), at(2), at(3), at(4), number(fields[5]))
            elif head[0] == "k":
                d.k(prefix + fields[1][1:], prefix + fields[2][1:], number(fields[3]))
            elif head[0] in "mqd":
                k = next(k for k in range(2, len(fields)) if fields[k] in models)
                nodes = [at(j) for j in range(1, k)]
                given = {n: number(v) for n, v in (f.split("=") for f in fields[k + 1:] if "=" in f)}
                if head[0] == "q" and len(nodes) == 3:
                    nodes.append("0")
                if head[0] in "qd":
                    bare = [f for f in fields[k + 1:] if "=" not in f and f != "off"]
                    given = {"area": number(bare[0]) if bare else given.get("area", 1.0)}
                m = given.pop("m", 1)
                d.x(fields[k], *nodes, m=m, **given)
            else:
                raise ValueError(f"{title}: no reader for {' '.join(fields)[:60]}")

    def control(fields):
        if fields[0] == ".tran":
            values = [number(f) for f in fields[1:] if f != "uic"]
            d.analysis = ("tran", values[0], values[1]) + ((values[3],) if len(values) > 3 else ())
        elif fields[0] == ".dc":
            d.analysis = ("dc", fields[1], *(number(f) for f in fields[2:5]))
        elif fields[0] in (".ic", ".nodeset"):
            pairs = re.findall(r"v\s+(\S+)=(\S+)", " ".join(fields[1:]))
            (d.nodesets if fields[0] == ".nodeset" else d.given).extend((n, number(v)) for n, v in pairs)
        elif fields[0] in (".print", ".plot", ".probe"):
            d.printed += [n for n in re.findall(r"\bv\s+([\w$#.+-]+)", " ".join(fields[1:]))]
        elif not fields[0].startswith(".opt") and fields[0] not in (".end", ".width", ".op", ".temp", ".four", ".global", ".tf"):
            raise ValueError(f"{title}: no reader for {' '.join(fields)[:60]}")

    d.given, d.printed = [], []
    expand(top, lambda n: "0" if n in ("0", "gnd") else n, "")
    seen = [n for n in dict.fromkeys(d.printed) if n in d.known and n != "0"]
    d.watch = seen[:24] or d.nodes[:: max(1, len(d.nodes) // 16)][:16]
    # An .ic without uic holds the nodes while the operating point is found; ours is a nodeset, which lets go.
    d.nodesets += d.given + STATE.get(title, [])
    return d


def circuitsim90(name):
    return lambda: read(os.path.join(ROOT, "circuitsim90", name + ".cir"), name)


def power_grid(name):
    def make():
        d = read(os.path.join(ROOT, "ibmpg", name + ".spice.bz2"), name)
        d.watch = d.nodes[:: len(d.nodes) // 16][:16]
        return d
    return make
