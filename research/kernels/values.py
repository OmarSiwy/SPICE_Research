#!/usr/bin/env python3
"""Every transistor card of SkyWater's 130 nm process, typical corner, by value: the core against ngspice on one and the same deck.

    python3 -I values.py <circuit-spice> <ngspice> <kit> [fingers] [<part of a type's name>...]

<kit> is an installed `sky130A`; nothing of it is stored here. A card is one deck: a transistor in the middle of its bin at twenty-four biases,
three times over with a small signal at the drain, the gate and the bulk. So each program gives the currents at rest and the
nine conductances and nine capacitances its terminals show. Expressions of a card are evaluated with the kit's typical corner, every mismatch term at
zero (its switch is), and a name the kit does not define stops the script. `version` is 4.8.2, `tnoimod` 0 (no noise is asked).
A transistor has the areas, perimeters and squares the kit's drawing gives it (`xschem/sky130_fd_pr/nfet_01v8.sym`): 0.29 um of diffusion a side, so
a wide one has a fraction of a square. `fingers`: four of them side by side with their distances to the trench (`sa`, `sb`, `sd`). ngspice 47 is no
judge of those: it writes the stress on the mobility over (`b4temp.c:1763`), which 45.2 does not and the source of 23 December 2026 has mended.
A card is off where a number differs by more than 1e-8 of itself, of a thousandth of the largest of its kind on that card, and by more than
1e-15 A, 1e-15 S or 1e-21 F; with a body network of a milliohm, by more than four units in its last place, 4.5e-13 A or S;
and by more than five of a volt across the ends' few milliohms (of 6,789 such currents of the 918 cards none is off by more than 4.1). Where ngspice finds no operating point at these tolerances, both run at looser ones and 1e-6 is asked."""
import array, collections, concurrent.futures, glob, os, re, subprocess, sys, tempfile

CORE, NGSPICE, KIT = sys.argv[1:4]
FINGERS = "fingers" in sys.argv[4:]
SHAPE = (4 if FINGERS else 1), 2.9e-7  # fingers, and the diffusion at each side of a gate
ONLY = [word for word in sys.argv[4:] if word != "fingers"]
SPICE, TECH = KIT + "/libs.ref/sky130_fd_pr/spice/", KIT + "/libs.tech/ngspice/"
FLOOR, FREQUENCY = 1e-3, 1e6
LEAST = {"current": 1e-15, "conductance": 1e-15, "capacitance": 1e-21}
TRIES = (("reltol=1e-9 abstol=1e-18 vntol=1e-13", 1e-8), ("reltol=1e-7 abstol=1e-15 vntol=1e-10", 1e-6))
BIASES = [(vd, vg, vb) for vg in (0.0, 0.3, 0.6, 1.0, 1.8) for vd, vb in ((0.05, 0.0), (0.6, 0.0), (1.8, 0.0), (1.8, -0.9))] + [
    (1.8, -1.0, 0.0), (0.05, -1.0, -0.9), (-0.6, 1.0, 0.0), (0.6, 0.6, 0.4)]  # the gate below the source, both ends exchanged, the bulk forward


def joined(path):
    text = "\n".join(line for line in open(path, errors="replace") if not line.lstrip().startswith("*"))
    return re.sub(r"\n\s*\+", " ", re.sub(r"\n\s*\n+", "\n", text))


def corner():
    """Every `.param` of the typical corner, by its lower-case name: later files win, as they do where the library includes them."""
    found = {}
    files = [TECH + "parameters/" + n + ".spice" for n in ("invariant", "typical", "lod")] + sorted(glob.glob(TECH + "corners/tt/*.spice"))
    files += [TECH + "corners/tt.spice"] + sorted(glob.glob(SPICE + "*__tt_discrete.corner.spice")) + sorted(glob.glob(SPICE + "*__tt.corner.spice")) + sorted(glob.glob(SPICE + "*mismatch.corner.spice"))
    for path in files:
        if os.path.exists(path):
            for line in re.findall(r"(?im)^\s*\.param\s.*$", joined(path)):
                for name, text in re.findall(r"(\w+)\s*=\s*('[^']*'|\{[^}]*\}|[^\s=]+)", line):
                    found[name.lower()] = text
    return found


class Names(dict):
    def __missing__(self, name):
        low = name.lower()
        if low in ("l", "w", "mult", "nf", "m"):
            return 1.0  # under the root of a mismatch term, whose switch is zero
        if low.startswith("mc_") or low in ("sigma", "mc"):
            return 0.0
        if low == "sqrt":
            return lambda x: abs(x) ** 0.5
        if low in ("agauss", "gauss"):
            return lambda nominal, *_: 0.0
        if low not in PARAMETERS:
            raise SystemExit(f"{name} is defined nowhere in the kit")
        return value(PARAMETERS[low])


def value(text):
    text = text.strip("{}'")
    try:
        return float(text)
    except ValueError:
        return float(eval(text, {"__builtins__": {}}, Names()))


def spelled(number):
    """As the kit writes it: ngspice 47 reads `1e+23` as a hair more than `1.0e+23`."""
    return re.sub(r"^(-?\d+)e", r"\1.0e", repr(number))


def cards(path):
    for line in re.findall(r"(?im)^\s*\.(?:param|subckt)\s.*$", joined(path)):  # what the file defines for itself
        for name, text in re.findall(r"(sky130\w+)\s*=\s*('[^']*'|\{[^}]*\}|[^\s=]+)", line):
            PARAMETERS.setdefault(name.lower(), text)
    for line in re.findall(r"(?im)^\s*\.model\s.*$", joined(path)):
        words = line.split()
        if words[2].lower() in ("nmos", "pmos"):
            given = {k.lower(): v for k, v in re.findall(r"(\w+)\s*=\s*('[^']*'|\{[^}]*\}|[^\s]+)", line)}
            level = given.pop("level", "54")
            if float(level) not in (14.0, 54.0):
                continue
            given.pop("version", None)
            yield words[1], words[2].lower(), {k: value(v) for k, v in given.items()} | {"tnoimod": 0.0}


def deck(kind, card, tolerances=TRIES[0][0]):
    size = {k: card.get(k) for k in ("lmin", "lmax", "wmin", "wmax")}
    w = (size["wmin"] + size["wmax"]) / 2 if size["wmax"] else 1e-6
    l = (size["lmin"] + size["lmax"]) / 2 if size["lmax"] else 0.15e-6
    sign = 1 if kind == "nmos" else -1
    nf, side = SHAPE
    drains, sources = (nf + 1) // 2, (nf + 2) // 2
    line = (f"w={nf * w!r} l={l!r} nf={nf} ad={drains * w * side!r} as={sources * w * side!r} pd={2 * drains * (w + side)!r} ps={2 * sources * (w + side)!r} "
            f"nrd={side / (nf * w)!r} nrs={side / (nf * w)!r}" + (" sa=2.65e-7 sb=2.65e-7 sd=2.8e-7" if FINGERS else ""))
    lines = ["a card at its biases", f".model t {kind} level=54 version=4.8.2 " + " ".join(f"{k}={spelled(v)}" for k, v in card.items())]
    names = []
    for at, bias in enumerate(BIASES):
        for driven in range(3):
            of = f"{at}_{driven}"
            for terminal, volts, k in zip("dgb", bias, range(3)):
                lines.append(f"v{terminal}{of} {terminal}{of} 0 dc {sign * volts!r}" + (" ac 1" if k == driven else ""))
                names.append(f"v{terminal}{of}")
            lines.append(f"m{of} d{of} g{of} 0 b{of} t {line}")
    lines += [".options " + tolerances + " itl1=500", ".op", f".ac lin 1 {FREQUENCY!r} {FREQUENCY!r}", ".end", ""]
    return "\n".join(lines), names, (w, l)


def plots(path):
    """A raw file's plots: name, then values by variable, the first point alone."""
    data, at, found = open(path, "rb").read(), 0, {}
    while (start := data.find(b"Plotname:", at)) >= 0:
        end = data.find(b"Binary:\n", start) + 8
        if end < 8:
            break  # a run that stopped leaves a plot without values
        head = data[start:end].decode()
        columns = int(re.search(r"No\. Variables: *(\d+)", head)[1])
        points = int(re.search(r"No\. Points: *(\d+)", head)[1])
        both = "complex" in re.search(r"Flags: *(.*)", data[max(0, start - 200):end].decode(errors="replace"))[1] or "complex" in head
        words = columns * points * (2 if both else 1)
        numbers = array.array("d", data[end:end + 8 * words])
        names = re.findall(r"^\s*\d+\s+(\S+)", head[head.index("Variables:\n") if "Variables:\n" in head else 0:], re.M)
        found["ac" if both else "op"] = {n.lower(): complex(numbers[2 * i], numbers[2 * i + 1]) if both else numbers[i] for i, n in enumerate(names)}
        at = end + 8 * words
    return found


def ran(program, text, folder):
    """The plots of a run, or the first sentence of its refusal."""
    path, raw = folder + "/a.sp", folder + "/a.raw"
    if os.path.exists(raw): os.remove(raw)
    open(path, "w").write(text)
    call = [CORE, path, f"out={raw}", "format=raw", "threads=1"] if program == CORE else [program, "-b", "-r", raw, path]
    done = subprocess.run(call, capture_output=True, text=True, errors="replace", cwd=folder)
    found = plots(raw) if os.path.exists(raw) else {}
    if set(found) != {"op", "ac"}:
        return next((l for l in (done.stderr + done.stdout).splitlines() if "refused" in l or "rror" in l or "atal" in l or "NOT COMPLETE" in l), "no answer")[-160:]
    return found


def numbers(found, names):
    """Currents, conductances and capacitances, each a list in the deck's order."""
    get = lambda plot, n: plot.get(f"i({n})", plot.get(f"{n}#branch"))
    rest = [get(found["op"], n) for n in names]
    small = [get(found["ac"], n) for n in names]
    if None in rest or None in small:
        return None
    return {"current": rest, "conductance": [-z.real for z in small], "capacitance": [-z.imag / (2 * 3.141592653589793 * FREQUENCY) for z in small]}


def compared(job):
    """The card's worst share over its allowance, by kind, or why there is none."""
    file, name, kind, card = job
    for tolerances, share in TRIES:
        text, names, size = deck(kind, card, tolerances)
        with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
            a, b = ran(CORE, text, folder), ran(NGSPICE, text, folder)
        if not isinstance(b, str):
            break
    for who, found in (("core", a), ("ngspice", b)):
        if isinstance(found, str): return file, name, f"{who}: {found}", None, size
    a, b = numbers(a, names), numbers(b, names)
    worst = {}
    # Four units in the last place of the largest conductance of a body network, and of a volt across it.
    rounding = 4.5e-16 / min(card.get("rbps", 50.0), card.get("rbpd", 50.0)) if card.get("rbodymod", 0) else 0
    if card.get("rsh", 0) > 0: rounding += 1.1e-15 * SHAPE[0] * size[0] / (SHAPE[1] * card["rsh"])
    for what in b:
        least = LEAST[what] if what == "capacitance" else max(LEAST[what], rounding)
        most = max(map(abs, b[what]))
        worst[what] = max((abs(x - y) / max(share * abs(y), share * FLOOR * most, least), abs(x - y) / max(abs(y), 1e-300), i) for i, (x, y) in enumerate(zip(a[what], b[what])))
    return file, name, None, worst, size


if __name__ == "__main__":
    PARAMETERS = corner()
    files = sorted(glob.glob(SPICE + "*fet*__tt.pm3.spice"))
    files += sorted(f for f in glob.glob(SPICE + "*fet*.pm3.spice") if "__" not in os.path.basename(f)[len("sky130_fd_pr__"):] and not os.path.exists(f.replace(".pm3", "__tt.pm3")))
    jobs = [(os.path.basename(f)[len("sky130_fd_pr__"):].split(".pm3")[0], *c) for f in files if not ONLY or any(o in f for o in ONLY) for c in cards(f)]
    types = collections.defaultdict(list)
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        for got in pool.map(compared, jobs): types[got[0]].append(got)
    total = collections.Counter()
    for file, rows in types.items():
        said = collections.Counter(r[2] for r in rows if r[2])
        good = [r for r in rows if r[3]]
        off = [r for r in good if any(w[0] > 1 for w in r[3].values())]
        total.update(cards=len(rows), compared=len(good), off=len(off))
        most = {k: max(r[3][k][1] for r in off if r[3][k][0] > 1) if any(r[3][k][0] > 1 for r in off) else 0 for k in ("current", "conductance", "capacitance")} if off else {}
        print(f"{file:24} {len(rows):4} cards, {len(good):4} compared, {len(off):4} off" + "".join(f"; {k} by {v:.1e}" for k, v in most.items() if v), *(f"\n    {n} x {t}" for t, n in said.items()), flush=True)
        for r in sorted(off, key=lambda r: -max(w[0] for w in r[3].values()))[:3]:
            what, (_, share, at) = max(r[3].items(), key=lambda w: w[1][0])
            print(f"    {r[1]} w={r[4][0]:.3g} l={r[4][1]:.3g}: {what} {share:.2e} of itself at bias {BIASES[at // 9]}, entry {'dgb'[at % 3]} by {'dgb'[at // 3 % 3]}")
    print(dict(total))
