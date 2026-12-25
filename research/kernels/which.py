#!/usr/bin/env python3
"""Which kernel evaluates each transistor card of SkyWater's 130 nm process, and what keeps a card from one. The core answers: every
card is asked through the timing driver on one transistor, whose report names what evaluated it (`admit`, the shapes' own rule).

    python3 -I which.py cards <vs-driver> <folder>       every card: its kernel, and the parameters outside the range `models/bsim4va.va` declares
    python3 -I which.py why <vs-driver> <folder>         one card of each type and set of selectors: the fewest parameters that, left at
                                                         the model's default, let a built kernel take it (delta debugging)

<folder> is `sky130_fd_pr/spice` of an installed process kit; nothing of it is stored here. Expressions are read with every mismatch and
corner parameter at zero, which for the types without a `__tt` file also zeroes `toxe`, `cjs`, `cjsws` and `cjswgs`: not the process's.
A card outside a declared range is refused, so both were run with a driver whose copy of the model declares none (the `from` clauses of
its `MPR` and `MPI` macros taken out); the ranges are read from the model as it is. The driver needs the coverage branch's deck reader."""
import collections, concurrent.futures, glob, os, re, subprocess, sys, tempfile

WHAT, DRIVER, FOLDER = sys.argv[1:4]
MODEL = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "models", "bsim4va.va"), errors="replace").read()
KNOWN = {name.lower() for name in re.findall(r"`[MI]P[A-Za-z]+\(\s*(\w+)", MODEL)}
RANGES = {name.lower(): (float(low), float(high)) for name, low, high in re.findall(
    r"`MP[RI](?:cc|oo|co|oc)\(\s*(\w+)\s*,[^,]*,[^,]*,\s*([-\d.eE+]+)\s*,\s*([-\d.eE+]+)\s*,", MODEL)}
SIZES = {"lmin", "lmax", "wmin", "wmax"}


class Names(dict):
    def __missing__(self, name):
        if name.lower() in ("l", "w", "mult", "nf"):
            return 1.0          # under the root of a mismatch term whose switch is zero
        return {"sqrt": lambda x: abs(x) ** 0.5, "agauss": lambda *_: 0.0}.get(name.lower(), 0.0)


def value(text):
    text = text.strip("{}'")
    try:
        return float(text)
    except ValueError:
        return float(eval(text, {"__builtins__": {}}, Names()))


def cards(path):
    """(parameters, bin's sizes) of every BSIM4 card of a file."""
    text = "\n".join(line for line in open(path, errors="replace") if not line.lstrip().startswith("*"))
    text = re.sub(r"\n\s*\+", " ", re.sub(r"\n\s*\n+", "\n", text))
    for line in re.findall(r"(?im)^\s*\.model\s.*$", text):
        kind = line.split()[2].lower()
        if kind in ("nmos", "pmos"):
            given = {k.lower(): value(v) for k, v in re.findall(r"(\w+)\s*=\s*('[^']*'|\{[^}]*\}|[^\s]+)", line) if k.lower() != "version"}
            yield {**{k: v for k, v in given.items() if k in KNOWN}, "type": 1.0 if kind == "nmos" else -1.0}, {k: given[k] for k in SIZES & set(given)}


def ask(card, size):
    """The kernel that takes the card, None for the model's own code, or the error it is refused with."""
    w, l = ((size.get(a + "min", d) + size.get(a + "max", d)) / 2 for a, d in (("w", 1e-6), ("l", 0.15e-6)))
    side = 2.9e-7  # as the kit's drawing has it, `research/kernels/values.py`; and no noise is asked, for which the reader sets `tnoimod`
    shape = {"w": w, "l": l, "ad": w * side, "as": w * side, "pd": 2 * (w + side), "ps": 2 * (w + side), "nrd": side / w, "nrs": side / w}
    card = card | {"tnoimod": 0.0}
    text = lambda values: " ".join(f"{k}={v!r}" for k, v in values.items())
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        with open(folder + "/deck", "w") as file:
            file.write(f"node d\nnode g\nvdc d 0 1.0\nvdc g 0 1.0\ncard c bsim4va 1 geometry {text(shape)} parameters {text(card)}\nx c 1 d g 0 0\nop\n")
        done = subprocess.run([DRIVER, folder + "/deck", folder + "/out", "workers=1", "repeats=1"], capture_output=True, text=True)
        said = open(folder + "/out").read() if os.path.exists(folder + "/out") else ""
    found = re.search(r"^evaluation bsim4va (kernel|vera) \d+ (\S+)", said, re.M)
    return (found[2] if found[1] == "kernel" else None) if found else "refused: " + done.stderr.strip().split("\n")[0]


def smallest(card, size):
    def taken(out):
        return str(ask({k: v for k, v in card.items() if k not in out}, size)).startswith("bsim4va_")
    part, pieces = [k for k in card if k != "type"], 2
    if not taken(set(part)):
        return None
    while len(part) > 1:
        length = max(1, len(part) // pieces)
        for at in range(0, len(part), length):
            rest = part[:at] + part[at + length:]
            if taken(set(rest)):
                part, pieces = rest, max(pieces - 1, 2)
                break
        else:
            if pieces >= len(part):
                break
            pieces = min(len(part), 2 * pieces)
    return {k: card[k] for k in part}


def selectors(card):
    return tuple(sorted((k, v) for k, v in card.items() if k.endswith("mod")))


files = sorted(glob.glob(FOLDER + "/*fet*__tt.pm3.spice"))
files += sorted(f for f in glob.glob(FOLDER + "/*fet*.pm3.spice") if "__" not in os.path.basename(f)[len("sky130_fd_pr__"):] and not os.path.exists(f.replace(".pm3", "__tt.pm3")))
for path in files:
    name, all_cards = os.path.basename(path)[len("sky130_fd_pr__"):].split(".pm3")[0], list(cards(path))
    if WHAT == "cards":
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            kernels = collections.Counter(map(str, pool.map(lambda c: ask(*c), all_cards)))
        outside = collections.Counter(k for card, _ in all_cards for k, v in card.items() if k in RANGES and not RANGES[k][0] <= v <= RANGES[k][1])
        within = sum(all(not (k in RANGES and not RANGES[k][0] <= v <= RANGES[k][1]) for k, v in card.items()) for card, _ in all_cards)
        print(f"{name:24} {len(all_cards):4} cards, {within} within the declared ranges; kernels {dict(kernels)}; outside:", ", ".join(f"{k} {n}" for k, n in outside.most_common()), flush=True)
    else:
        for of, (card, size) in {selectors(card): (card, size) for card, size in reversed(all_cards)}.items():
            why = smallest(card, size)
            print(f"{name:24} {dict((k, v) for k, v in of if k in ('rbodymod', 'rgatemod', 'rdsmod', 'mobmod', 'capmod'))} kept from a kernel by {why}", flush=True)
