#!/usr/bin/env python3
"""Does `.hb` or `.pss` say of a period that does not last that it does not, and of no other? The lines are KILL.md's (DECISIONS P25).

Usage: python3 judge.py list <program>                 the answers of ../balance-next/logs/g-fooled.txt that are silent there and wrong
       python3 judge.py drawn <program> <seed> <many>  circuits drawn until <many> that the check of P15 lets pass have parted; those that come back are counted beside
       python3 judge.py pss <program>                  the list's circuits by `.pss` of 256 steps
       python3 judge.py decks <main> <program>         the periodic decks of ../balance-next/bytes.py: who is warned, and what the check costs
       python3 judge.py arrays <main> <program> [<seed> <many>]   circuits of equal parts, folded and whole: the named ones, or <many> drawn that fold
       python3 judge.py hidden <program> <seed> <many> nodes that settle or grow each by itself, by a rate that is typed: who is told?
       python3 judge.py words <before> <program>       every circuit of `list`, `pss`, `drawn` 2912, `arrays` 2913 and those named: who says other words, or other bytes?
       python3 judge.py oneway <before> <program> <seed> <many>  transistors between meshes of wires: what the program before finds by looking, this one has to find
The truth of `drawn`, `pss` and of a warned deck is a transient begun at the point found and pushed by 100 nA. Ends with 1 where a line is missed. Needs numpy, `decks` perf."""
import concurrent.futures
import glob
import itertools
import os
import random
import re
import shutil
import statistics
import subprocess
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
for folder in ("balance-next", "balance", "periodic"):
    sys.path.insert(0, os.path.join(os.path.dirname(HERE), folder))
import fooled  # noqa: E402
from fooled import MOS, hertz, inverter  # noqa: E402
from waves import plots_of  # noqa: E402

PARTED = 1e-2
SAYS = re.compile(r"no circuit keeps it: a small push of (.*?),? grows (over a million|[0-9.]+) times in a period(, turned over)?")


def ran(program, text, threads=1, limit=900):
    """The plots of a deck by (name, columns, rows), and what was said."""
    with tempfile.TemporaryDirectory() as folder:
        with open(f"{folder}/d.cir", "w") as file:
            file.write(text)
        told = subprocess.run([program, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", f"threads={threads}"], capture_output=True, text=True, timeout=limit)
        plots = plots_of(open(f"{folder}/o.raw", "rb").read()) if os.path.exists(f"{folder}/o.raw") else []
    said = (told.stdout + told.stderr).replace(folder, "")
    return [(name, columns, np.array([[rows.at(row, column) for column in range(len(columns))] for row in range(len(rows))])) for name, columns, rows in plots if len(rows)], said


def harmonics(plot, period, count):
    """Per column the mean and `count` harmonics of the plot's last `period`, each twice its coefficient, and the swing."""
    _, columns, rows = plot
    time = rows[:, 0].real
    grid = np.linspace(time[-1] - period, time[-1], 8001)
    turns = np.exp(-2j * np.pi * np.outer(np.arange(count + 1), (grid - grid[0]) / period))
    found = {}
    for at, column in enumerate(columns[1:], 1):
        wave = np.interp(grid, time, rows[:, at].real)
        values = 2 * np.trapezoid(turns * wave, grid, axis=1) / period
        found[column] = np.concatenate(([values[0] / 2], values[1:])), np.ptp(wave)
    return found


def apart(found, plot, period):
    """The furthest harmonic of any column of the plot from the one found, over the plot's swing, and where. Not the mean and the first alone, as `waves.compare`: a tank that swings at five times the tone has neither."""
    worst = 0.0, ""
    for column, (values, swing) in harmonics(plot, period, len(next(iter(found.values()))) - 1).items():
        if swing > (1e-6 if column.startswith("v(") else 1e-12):
            off = np.abs(values - found[column]) / swing
            worst = max(worst, (float(off.max()), f"{column} harmonic {off.argmax()}"))
    return worst


def period_of(plots):
    """The period found: the mean and the harmonics of every column, the volts it begins at, and its length; null for none."""
    for name, columns, rows in plots:
        if "Harmonic" in name:
            volts = {column: rows[:, at].real.sum() for at, column in enumerate(columns) if column.startswith("v(")}
            return {column: rows[:, at] for at, column in enumerate(columns) if at}, volts, 1 / rows[1, 0].real
        if "Periodic" in name:
            length = rows[-1, 0].real
            return {column: values for column, (values, _) in harmonics((name, columns, rows), length, 16).items()}, {column: rows[0, at].real for at, column in enumerate(columns) if column.startswith("v(")}, length
    return None


def parts(program, deck, found, growth=0.0, cycles=600):
    """How far a transient begun at the point found and pushed ends from the period found, and where."""
    values, volts, period = found
    node = next(n for n in ("x", "a", "q", "n0", "o", "c1", "p", "m") if re.search(rf"(?m)^[rcmb]\w* .*\b{n}\b", deck))
    bare = re.sub(r"(?mi)^\.ic.*\n", "", deck)
    cycles = int(min(max(cycles, 12 / growth if growth > 0 else 0), 6000))
    for window in (1e-6 * period, 1e-3 * period, None):
        span, step = (window, window / 1e4) if window else (cycles * period, period / 1000)
        first = 0 if window else (cycles - 2) * period
        push = span if window else period
        begin = ".ic " + " ".join(f"{name}={value:.15g}" for name, value in volts.items()) + "\n"
        text = f"t\n{bare}{begin}ikick 0 {node} pulse(0 100n 0 {push / 100:g} {push / 100:g} {push / 5:g} 1)\n.tran {step:g} {span:.12g} {first:.12g} {step:g} uic\n.end\n"
        plots = [plot for plot in ran(program, text)[0] if "ransient" in plot[0]]
        if not plots:
            return None, "no transient"
        name, columns, rows = plots[0]
        volts = {column: rows[-1, at].real for at, column in enumerate(columns) if column.startswith("v(")}
    return apart(values, plots[0], period)


def strongarm(farads, clock, width):
    """A comparator with nothing between its inputs: it parts within every period and is reset."""
    return (MOS + f"vdd v 0 1.1\nvck ck 0 {clock}\nvp p 0 0.7\nvn n 0 0.7\nmt t ck 0 0 n w=4u l=0.1u\nm1 x p t 0 n w=4u l=0.1u\nm2 y n t 0 n w=4u l=0.1u\n"
            f"m3 a b x 0 n w={width}u l=0.1u\nm4 b a y 0 n w={width}u l=0.1u\nm5 a b v v p w={width}u l=0.1u\nm6 b a v v p w={width}u l=0.1u\nmr1 a ck v v p w=2u l=0.1u\nmr2 b ck v v p w=2u l=0.1u\n"
            f"mr3 x ck v v p w=1u l=0.1u\nmr4 y ck v v p w=1u l=0.1u\n" + "".join(f"c{node} {node} 0 {farads}\n" for node in "abxyt"))


def shorted(farads, clock, width):
    """A latch with a switch between its sides."""
    return MOS + f"vdd v 0 1.1\nvck ck 0 {clock}\n" + inverter(1, "a", "b") + inverter(2, "b", "a") + f"ms a ck b 0 n w={width:.3g}u l=0.1u\nc1 a 0 {farads}\nc2 b 0 {farads}\n"


def pumped(farads, tone, depth):
    """A conductance that is negative for a part of the period."""
    return f"vck ck 0 sin(0 1 {tone})\nvin i 0 sin(0 0.1 {tone})\nr1 i x 100k\nb1 x 0 i='1m*({depth:.4g}+v(ck))*v(x)+1m*v(x)*v(x)*v(x)'\nc1 x 0 {farads}\n"


def tank(henries, farads, siemens, amps, tone):
    return f"l1 x 0 {henries:.4g}\nc1 x 0 {farads:.4g}\nb1 x 0 i='{siemens:.4g}*v(x)+1m*v(x)*v(x)*v(x)'\ni1 0 x sin(0 {amps:.3g} {tone})\n"


def one_way(r, tone):
    """A row of stages, each of which hears the one before alone: it lasts, however large what comes through is for a while. One of them may be switched."""
    alike = r.random() < 0.5
    rate = 10 ** r.uniform(-2, 1.5) * float(tone)
    text = f"vl lo 0 sin(0 1 {tone})\nik 0 x sin(0 1n {tone})\nr0 x 0 1k\nc0 x 0 {1e-3 / rate:.4g}\n"
    before = "x"
    for k in range(1, r.randint(2, 10)):
        own = rate if alike else 10 ** r.uniform(-2, 3) * float(tone)
        siemens = 1e-3 * 10 ** (1 if alike else r.uniform(-1, 3))
        switched = "*(1+tanh(5*v(lo)))" if r.random() < 0.2 else ""
        text += f"b{k} 0 n{k} i='{siemens:.4g}*v({before}){switched}'\nr{k} n{k} 0 1k\nc{k} n{k} 0 {1e-3 / own:.4g}\n"
        before = f"n{k}"
    return text


def draw(number, seed):
    """A name, a deck without its card, the tone and the harmonics: half of `fooled.drawn`'s families, half of those that part and come back within a period, or swing by themselves."""
    r = random.Random(seed * 1000003 + number)
    if r.random() < 0.5:
        sys.argv[:] = (sys.argv + [""] * 5)[:5] + [str(seed)]
        name, text = fooled.drawn(number)
        deck, card = text.split("\n", 1)[1].split(".hb ")
        return name, deck, *card.split()[:2]
    kind = r.choice(("ring", "tank", "divider", "strongarm", "shorted", "pumped", "row", "row"))
    far = lambda low, high: f"{10 ** r.uniform(low, high):.3g}"
    tone = f"{10 ** r.uniform(6, 9.7):.4g}"
    period = 1 / float(tone)
    clock = r.choice((f"sin(0.55 0.55 {tone})", f"pulse(0 1.1 0 {period / 10:.5g} {period / 10:.5g} {r.uniform(0.2, 0.6) * period:.5g} {period:.8g})"))
    if kind == "ring":
        stages = r.choice((3, 5, 7))
        deck = fooled.ring(stages, far(-17, -13), f"sin(1.1 {r.uniform(0, 0.1):.3g} {tone})", f"ik 0 n0 sin(0 {10 ** r.uniform(-8, -5):.3g} {tone})\n")
    elif kind == "tank":
        henries, farads = 10 ** r.uniform(-8, -5), 10 ** r.uniform(-12, -9)
        tone = f"{r.choice((0.2, 0.5, 1, 1.01, 2, 4)) * r.uniform(0.9, 1.1) / (2 * np.pi * np.sqrt(henries * farads)):.6g}"
        deck = tank(henries, farads, r.choice((-1, -1, 1)) * r.uniform(0.01, 0.3) * np.sqrt(farads / henries), 10 ** r.uniform(-6, -2), tone)
    elif kind == "divider": deck = fooled.divider_of_currents(far(-15, -13), tone, r.choice((1, 1.001, 1.02)))
    elif kind == "strongarm": deck = strongarm(far(-16, -12.5), clock, r.choice((1, 2, 4)))
    elif kind == "shorted": deck = shorted(far(-16, -12.5), clock, r.uniform(0.2, 8))
    elif kind == "row": deck = one_way(r, tone)
    else: deck = pumped(far(-16, -11), tone, r.uniform(-0.5, 1.2))
    return f"{kind} {number}", deck, tone, str(r.choice((4, 8, 16, 32, 32, 64)))


def cells(name, count, line, r, gains, feeds):
    """`count` cells on `line`: C x' = own x - x^3, less `feeds[0]` of the line, that each cell tells its share of the sum. One of two nodes hears itself through the second, a hundred times faster."""
    own, second = gains
    text = ""
    for k in range(count):
        x = f"x{name}k{k}"
        through = f"y{name}k{k}" if second else x
        if second:
            text += f"r{x} {x} {through} 1k\nc{through} {through} 0 10p\n"
        text += f"c{x} {x} 0 1n\nb{x} {x} 0 i='{-own:.5g}m*v({through})+1m*v({x})*v({x})*v({x})+{feeds[0]:.5g}m*v({line})'\nbs{x} 0 {line} i='{feeds[1] / count:.6g}m*v({x})'\n"
    return text


def array(shape, r, tone="1meg"):
    """An array of `shape`, whose cells part by themselves or not and are held or driven apart by the lines they share, each at 1 kohm."""
    gains = r.choice((-1, 1)) * r.uniform(0.05, 0.8), r.random() < 0.3
    feeds = r.choice((-0.4, 0.3, 1, 2, 4)) * r.uniform(0.8, 1.2), 1
    text = f"ik 0 s sin(0 1u {tone})\nrs s 0 1k\n"
    line = lambda name: f"r{name} {name} 0 1k\n"
    if shape == "flat":
        return text + cells("", r.randint(17, 60), "s", r, gains, feeds)
    if shape == "two kinds":
        return text + cells("a", r.randint(17, 40), "s", r, gains, feeds) + cells("b", r.randint(17, 40), "s", r, (r.uniform(-0.8, 0.8), False), (r.uniform(0.5, 3), 1))
    if shape == "blocks":
        blocks = r.randint(3, 10)
        return text + "".join(line(f"l{b}") + f"bl{b} 0 l{b} i='{r2:.4g}m*v(s)'\nbt{b} 0 s i='{1 / blocks:.4g}m*v(l{b})'\n" + cells(f"{b}b", each, f"l{b}", r, gains, feeds) for r2, each in ((r.uniform(-0.5, 0.2), r.randint(4, 9)),) for b in range(blocks))
    if shape == "blocks of blocks":
        back = r.uniform(-0.5, 0.2)
        text += "".join(line(f"m{a}") + f"bm{a} 0 m{a} i='{back:.4g}m*v(s)'\nbu{a} 0 s i='0.25m*v(m{a})'\n" for a in range(4))
        return text + "".join(line(f"l{a}c{b}") + f"bl{a}c{b} 0 l{a}c{b} i='{back:.4g}m*v(m{a})'\nbt{a}c{b} 0 m{a} i='0.33333m*v(l{a}c{b})'\n" + cells(f"{a}c{b}b", 5, f"l{a}c{b}", r, gains, feeds) for a in range(4) for b in range(3))
    if shape == "neighbours":
        count = r.randint(17, 40)
        return text + cells("", count, "s", r, gains, feeds) + "".join(f"rn{k} xk{k} xk{(k + 1) % count} {r3:.4g}k\n" for r3 in (r.uniform(1, 9),) for k in range(count))
    rows, columns = r.choice(((8, 8), (4, 16), (5, 7), (3, 12)))
    along, across = r.uniform(-0.6, 0.6), r.uniform(-0.6, 0.6)
    text += "".join(line(f"w{i}") for i in range(rows)) + "".join(line(f"q{j}") for j in range(columns))
    for i, j in itertools.product(range(rows), range(columns)):
        x = f"x{i}y{j}"
        text += (f"c{x} {x} 0 1n\nb{x} {x} 0 i='{-gains[0]:.5g}m*v({x})+1m*v({x})*v({x})*v({x})+{feeds[0]:.5g}m*v(s)-{along:.5g}m*v(w{i})-{across:.5g}m*v(q{j})'\n"
                 f"bw{x} 0 w{i} i='{1 / columns:.6g}m*v({x})'\nbq{x} 0 q{j} i='{1 / rows:.6g}m*v({x})'\nbs{x} 0 s i='{1 / rows / columns:.6g}m*v({x})'\n")
    return text


def twice(case):
    """An array folded and whole, by one program: shape, how many elements it ran as, the growth told each way (0 for none, `none` for no answer), whether it was noted, whether P15 told it, and the check's share of the folded run."""
    name, deck, card = case
    before, program = sys.argv[2:4]
    folded, whole = (ran(program, f"t\n{deck}{option}{card}\n.end\n")[1] for option in ("", ".options fold=0\n"))
    size = re.search(r"with equal parts run as (\d+)", folded)
    if not size:
        return name, None
    pushes = [SAYS.search(said) for said in (folded, whole)]
    growths = ["none" if "NOT COMPLETE" in said else 0.0 if not push else np.log(1e6) if push[2].startswith("over") else np.log(float(push[2])) for said, push in zip((folded, whole), pushes)]
    old, new = (counted(one, f"t\n{deck}{card}\n.end\n", None)[0] for one in (before, program))
    empty = counted(before, f"t\n{deck}.op\n.end\n", None)[0]
    return name, int(size[1]), *growths, "not looked at in every way" in folded, any("is not kept" in said or "could not be compared" in said for said in (folded, whole)), (new - old) / max(old - empty, 1)


def arrays():
    """The lines of equal parts: whoever is told whole is told folded or noted, and nobody else."""
    if len(sys.argv) > 4:
        seed, many = int(sys.argv[4]), int(sys.argv[5])
        shapes = ("flat", "two kinds", "blocks", "blocks of blocks", "neighbours", "grid")
        cases = lambda: ((f"{shapes[k % 6]} {k}", array(shapes[k % 6], random.Random(seed * 1000003 + k)), random.Random(k).choice((".hb 1meg 8", ".pss 1meg 128"))) for k in itertools.count())
    else:
        many = None
        cases = lambda: iter(named())
    rows, offered, drawn = [], cases(), 0
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        while many is None or len(rows) < many:
            batch = list(itertools.islice(offered, 30))
            if not batch:
                break
            drawn += len(batch)
            rows += [row for row in pool.map(twice, batch) if row[1] is not None and "none" not in row[2:4] or many is None]
    broken, tally = 0, {}
    for name, size, *rest in rows:
        if size is None:
            print(f"{name:44} not folded")
            continue
        folded, whole, noted, told, share = rest
        verdict = ("P15 tells" if told else "ACCUSED" if folded and not whole else "SILENT" if whole and not folded and not noted else "told, a slower push" if whole and folded and not noted and abs(folded - whole) > 1e-2 * whole + 1e-3
                   else "both told" if whole and folded else "noted, whole is told" if whole else "noted, whole lasts" if noted else "both last")
        broken += verdict in ("ACCUSED", "SILENT")
        kind = re.sub(r" \d+$", "", name)
        tally.setdefault(kind, {}).setdefault(verdict, 0)
        tally[kind][verdict] += 1
        if many is None or verdict.isupper():
            print(f"{name:44} ran as {size:4} folded {folded if isinstance(folded, str) else f'{folded:.4g}'} whole {whole if isinstance(whole, str) else f'{whole:.4g}'} {verdict} {share:.2f}")
    for kind, verdicts in tally.items():
        print(f"{kind:44} {verdicts}")
    shares = [row[6] for row in rows if row[1] is not None]
    print(f"{drawn} circuits, {len(shares)} folded with an answer, {broken} against the lines; the check {statistics.median(shares):.3f} of the analysis on the median, {max(shares):.2f} at most")
    return broken > 0


def named():
    """The arrays the lead named, those that P25 was wrong about, and the grid on which every unknown of one size would be held or none."""
    latches = lambda count, one: MOS + "vdd v 0 sin(1.5 0.02 1g)\n" + "".join(f"rl{k} v a{k} 4k\nrr{k} v b{k} 4k\nma{k} a{k} b{k} t{'' if one else k} 0 n w=2u l=0.1u\nmb{k} b{k} a{k} t{'' if one else k} 0 n w=2u l=0.1u\ncl{k} a{k} 0 5f\ncr{k} b{k} 0 5f\n" + ("" if one else f"it{k} t{k} 0 100u\n") for k in range(count)) + (f"it t 0 {100 * count}u\n" if one else "")
    split = lambda count, rows, columns, along: "ik 0 s sin(0 1u 1meg)\nrs s 0 1k\n" + "".join(f"rw{i} w{i} 0 1k\n" for i in range(rows)) + "".join(f"rq{j} q{j} 0 1k\n" for j in range(columns)) + "".join(
        f"cx{i}y{j} x{i}y{j} 0 1n\nbx{i}y{j} x{i}y{j} 0 i='0.5m*v(x{i}y{j})+2m*v(s)-{along}m*v(w{i})-{along}m*v(q{j})'\nbw{i}y{j} 0 w{i} i='{1 / columns}m*v(x{i}y{j})'\nbq{i}y{j} 0 q{j} i='{1 / rows}m*v(x{i}y{j})'\nbs{i}y{j} 0 s i='{1 / rows / columns}m*v(x{i}y{j})'\n" for i in range(rows) for j in range(columns))
    fixed = lambda own, back: "ik 0 s sin(0 1u 1meg)\nrs s 0 1k\n" + cells("", 60, "s", None, (own, False), (back, 1))
    rings = MOS + "vdd v 0 sin(1.1 0.02 100meg)\n" + "".join(inverter(f"{k}s{j}", f"n{k}s{j}", f"n{k}s{(j + 1) % 3}") + f"c{k}s{j} n{k}s{j} 0 2f\n" for k in range(16) for j in range(3))
    deep = lambda own: "ik 0 s sin(0 1u 1meg)\nrs s 0 1k\n" + "".join(f"rm{a} m{a} 0 1k\nbu{a} 0 s i='0.25m*v(m{a})'\n" + "".join(f"rl{a}c{b} l{a}c{b} 0 1k\nbt{a}c{b} 0 m{a} i='0.333333m*v(l{a}c{b})'\n" + cells(f"{a}c{b}b", 5, f"l{a}c{b}", None, (own, False), (2, 1)) for b in range(3)) for a in range(4))
    for card in (".hb {} 8", ".pss {} 256"):
        yield f"60 steered latches, {card[:4]}", latches(60, False), card.format("1g")
        yield f"60 latches on one tail, {card[:4]}", latches(60, True), card.format("1g")
        yield f"16 rings, {card[:4]}", rings, card.format("100meg")
        yield f"60 cells held by their sum, {card[:4]}", fixed(0.5, 2), card.format("1meg")
        yield f"60 cells that last, {card[:4]}", fixed(-0.5, 2), card.format("1meg")
        yield f"cells on lines on lines, {card[:4]}", deep(0.5), card.format("1meg")
        yield f"the same, that last, {card[:4]}", deep(-0.5), card.format("1meg")
        yield f"a grid of 8 by 8 that lasts, {card[:4]}", split(0, 8, 8, 0.3), card.format("1meg")
        yield f"a grid of 8 by 8, a line of which grows, {card[:4]}", split(0, 8, 8, 0.7), card.format("1meg")
        yield f"a grid of 4 by 16, a line of which grows, {card[:4]}", split(0, 4, 16, 0.7), card.format("1meg")


def hidden(program, seed, many):
    """Circuits of 3 to 12 nodes, each with a conductance and 1 nF of its own, in half of them one below zero: that one grows by g T / C, and nothing else does."""
    def one(number):
        r = random.Random(seed * 1000003 + number)
        siemens = [r.uniform(0.02, 1) if r.random() < 0.6 else 10 ** r.uniform(0, 1.5) for _ in range(r.randint(3, 12))]
        grows = r.random() < 0.5
        if grows:
            siemens[r.randrange(len(siemens))] = -(10 ** r.uniform(-2, 0.3))
        deck = "ik 0 n0 sin(0 1n 1meg)\n" + "".join(f"g{k} n{k} 0 n{k} 0 {g:.6g}m\nc{k} n{k} 0 1n\n" for k, g in enumerate(siemens))
        said = ran(program, f"t\n{deck}{r.choice(('.hb 1meg 8', '.pss 1meg 128'))}\n.end\n")[1]
        push = SAYS.search(said)
        # A push of over 1e3 a period may be told by P15 in its place; none of these goes so far.
        right = "NOT COMPLETE" not in said and bool(push) == grows and (not grows or abs(np.log(float(push[2])) + min(siemens)) < 2e-3 * max(1, -min(siemens)))
        return right, grows, siemens, push[0] if push else ""
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        rows = list(pool.map(one, range(many)))
    for right, _, siemens, said in rows:
        if not right:
            print("WRONG", siemens, said)
    print(f"{many} circuits, {sum(row[1] for row in rows)} of them with a node that grows; {sum(not row[0] for row in rows)} wrong")
    return not all(row[0] for row in rows)


def meshes(r):
    """Transistors with their sources on a rail, one way from mesh to later mesh of resistors and capacitors, no two alike; in half of the circuits something leads back."""
    tone = f"{10 ** r.uniform(6, 9.5):.4g}"
    text = MOS + f"vdd v 0 1.1\nvin i 0 sin({r.uniform(0.3, 0.7):.3g} {r.uniform(0.02, 0.4):.3g} {tone})\n"
    ohms = lambda: f"{10 ** r.uniform(2, 5):.4g}"
    farads = lambda: f"{10 ** r.uniform(-16, -12.5):.4g}"
    layers = [[f"n{k}m{j}" for j in range(r.randint(1, 5))] for k in range(r.randint(2, 5))]
    for k, nodes in enumerate(layers):
        text += f"ri{k} {nodes[0]} {'i' if k == 0 else 'v'} {ohms()}\n"
        for j, node in enumerate(nodes):
            text += f"c{node} {node} 0 {farads()}\n"
            if j: text += f"r{node} {node} {r.choice(nodes[:j])} {ohms()}\n" + (f"cc{node} {node} {r.choice(nodes[:j])} {farads()}\n" if r.random() < 0.3 else "")
        if k:
            for m in range(r.randint(1, 4)):
                pull = r.random() < 0.3
                text += f"m{k}t{m} {r.choice(nodes)} {r.choice(layers[r.randrange(k)])} {'v v p' if pull else '0 0 n'} w={r.uniform(0.5, 20):.4g}u l=0.1u\n"
    back = r.random() < 0.6
    if back:
        early, late = sorted(r.sample(range(len(layers)), 2))
        one, other = r.choice(layers[early]), r.choice(layers[late])
        size = lambda: f"w={r.uniform(4, 40):.4g}u l=0.1u"
        load, coil = r.uniform(3e3, 2e4), 10 ** r.uniform(-9, -6)
        text += r.choice((
            f"rback {one} {other} {ohms()}\n", f"cback {one} {other} {farads()}\n", f"mback {one} {other} 0 0 n {size()}\n", f"mback v {other} {one} 0 n {size()}\n",
            # Two transistors that hear each other, by a wire or by capacitors alone, hung on the mesh.
            f"rp v p {load:.4g}\nrq v q {load:.4g}\nmp p q 0 0 n {size()}\nmq q p 0 0 n {size()}\nrpm p {one} {ohms()}\ncp p 0 {farads()}\ncq q 0 {farads()}\n",
            f"rp v p {load:.4g}\nrq v q {load:.4g}\nmp p gp 0 0 n {size()}\nmq q gq 0 0 n {size()}\ncpq p gq 1p\ncqp q gp 1p\nvb vb 0 {r.uniform(0.4, 0.6):.3g}\nrgp vb gp 100k\nrgq vb gq 100k\nrpm p {one} {ohms()}\n",
            # One whose own capacitance is the way back, between two tuned nodes, and one that rings on its source.
            f"mt d g 0 0 n {size()}\nvb vb 0 {r.uniform(0.4, 0.7):.3g}\nlg vb g {coil:.4g}\nld v d {coil * r.uniform(0.7, 1.5):.4g}\ncg g 0 {10 ** r.uniform(-14, -12):.4g}\ncd d 0 {10 ** r.uniform(-14, -12):.4g}\nrgm g {one} {10 ** r.uniform(4, 5):.4g}\n",
            f"mt v g s 0 n {size()}\nvb vb 0 {r.uniform(0.7, 1):.3g}\nlg vb g {coil:.4g}\ncs s 0 {10 ** r.uniform(-14, -12):.4g}\nrs s 0 {r.uniform(1e3, 1e4):.4g}\nrgm g {one} {10 ** r.uniform(4, 5):.4g}\n",
            f"gn {one} 0 {one} 0 {-10 ** r.uniform(-5, -3):.4g}\n"))
    return text, f".hb {tone} 8", back


def oneway(before, program, seed, many):
    """Whether what `before` finds by looking `program` finds too, which looks at nothing where nothing leads back."""
    drawn = [meshes(random.Random(seed * 1000003 + k)) for k in range(many)]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        said = list(pool.map(lambda one: [ran(own, f"t\n{one[0]}{one[1]}\n.end\n")[1] for own in (before, program)], drawn))
    found = [[SAYS.search(text) for text in pair] for pair in said]
    answered = [("NOT COMPLETE" not in pair[0]) and "Harmonic" in pair[0] for pair in said]
    differ = [k for k, (old, new) in enumerate(found) if bool(old) != bool(new)]
    for k in differ:
        print("DIFFERS", drawn[k], found[k][0] and found[k][0][0], "|", found[k][1] and found[k][1][0])
    grows = [bool(pair[0]) for pair in found]
    print(f"{many} circuits, {sum(answered)} with an answer; one way {sum(a and not d[2] for a, d in zip(answered, drawn))}, of which {sum(g and not d[2] for g, d in zip(grows, drawn))} grow by looking; "
          f"with a way back {sum(a and d[2] for a, d in zip(answered, drawn))}, of which {sum(g and d[2] for g, d in zip(grows, drawn))} grow; {len(differ)} differ")
    return bool(differ) or any(g and not d[2] for g, d in zip(grows, drawn))


def words(before, program):
    """Every deck of the lines above through two programs, by its bytes and its words."""
    cases = [(f"{name}, {count}", f"{deck}.hb {tone} {count}") for name, _, deck, tone, counts in fooled.every() for count in counts]
    cases += [(f"{name} .pss", f"{deck}.pss {tone} 256") for name, _, deck, tone, _ in fooled.every()]
    cases += [(name, f"{deck}.hb {tone} {count}") for name, deck, tone, count in (draw(k, 2912) for k in range(1000))]
    cases += [(name, deck + card) for name, deck, card in named()]
    shapes = ("flat", "two kinds", "blocks", "blocks of blocks", "neighbours", "grid")
    cases += [(f"{shapes[k % 6]} {k}", array(shapes[k % 6], random.Random(2913 * 1000003 + k)) + random.Random(k).choice((".hb 1meg 8", ".pss 1meg 128"))) for k in range(510)]

    def one(case):
        said = []
        for own in (before, program):
            with tempfile.TemporaryDirectory() as folder:
                with open(f"{folder}/d.cir", "w") as file:
                    file.write(f"t\n{case[1]}\n.end\n")
                told = subprocess.run([own, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, text=True, timeout=1800)
                raw = open(f"{folder}/o.raw", "rb").read() if os.path.exists(f"{folder}/o.raw") else b""
                said.append(((told.stdout + told.stderr).replace(folder, ""), re.sub(rb"(?m)^Date:.*$", b"", raw)))
        return said
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        rows = list(pool.map(one, cases))
    other, apart, sizes = 0, 0, []
    for (name, _), (old, new) in zip(cases, rows):
        push, noted = [SAYS.search(text) for text, _ in (old, new)], ["in every way" in text for text, _ in (old, new)]
        # Another verdict, note or byte is against the lines; another size is told by how far its exponent is off.
        if old[1] != new[1] or bool(push[0]) != bool(push[1]) or noted[0] != noted[1]:
            other += 1
            print(name, "OTHER BYTES" if old[1] != new[1] else "OTHER VERDICT", "|".join(one[0] if one else "nothing" for one in push), "| noted", *noted)
        elif push[0] and "in one of equal parts" in old[0] + new[0]:
            apart += old[0] != new[0]
        elif push[0] and "over a million" not in push[0][0] + push[1][0]:
            exponents = [float(np.log(float(one[2]))) for one in push]
            sizes.append(abs(exponents[1] / exponents[0] - 1))
            if sizes[-1] > 0.1:
                print(name, "OTHER SIZE", push[0][0], "|", push[1][0])
    print(f"{len(cases)} decks, {sum(bool(SAYS.search(new[0])) for _, new in rows)} warned of, {other} with another verdict, note or byte; the exponent of {len(sizes)} off by {np.median(sizes):.2g} on the median, "
          f"{np.quantile(sizes, 0.9):.2g} on nine in ten, {max(sizes):.2g} at most; {apart} warned of equal parts in other words")
    return other > 0


def judged(program, deck, card):
    """What is said of the answer: `none`, `told` by P15, or the growth, zero for none; and how far its transient parts."""
    plots, said = ran(program, f"t\n{deck}{card}\n.end\n")
    found = period_of(plots)
    if found is None or "NOT COMPLETE" in said:
        return "none", None, "", said
    if "is not kept" in said or "could not be compared" in said:
        return "told", None, "", said
    push = SAYS.search(said)
    growth = 0.0 if not push else np.log(1e6) if push[2].startswith("over") else np.log(float(push[2]))
    try:
        off, where = parts(program, deck, found, growth)
        if off is not None and off > PARTED and growth == 0:
            # What comes back slowly, behind stages that make much of it, is still away after 600 periods.
            off, where = parts(program, deck, found, growth, 6000)
    except (subprocess.TimeoutExpired, StopIteration) as error:
        off, where = None, repr(error)[:60]
    return growth, off, where, push[0] if push else ""


def tell(rows):
    """Prints what a line hangs on, and whether both hold: nine in ten of those that part are told, none that comes back."""
    asked = [row for row in rows if row[1] not in ("none", "told")]
    parted = [row for row in asked if row[2] is not None and row[2] > PARTED]
    back = [row for row in asked if row[2] is not None and row[2] <= PARTED]
    for name, growth, off, where, said in asked:
        if off is None or (off > PARTED) != (growth > 0):
            print(f"{'?' if off is None else 'MISSED' if off > PARTED else 'ACCUSED'} {name:44} off {off} {where} {said}")
    told, accused = sum(row[1] > 0 for row in parted), sum(row[1] > 0 for row in back)
    print(f"{len(rows)} asked, {sum(row[1] == 'none' for row in rows)} without an answer, {sum(row[1] == 'told' for row in rows)} told by P15, {len(asked) - len(parted) - len(back)} without a truth; {told} told of {len(parted)} that part; {accused} accused of {len(back)} that come back")
    return bool(told < 0.9 * len(parted) or accused > 0)


def listed(program):
    """Line 1's first half: the truth is the log's."""
    truth = {}
    for line in open(os.path.join(HERE, "..", "balance-next", "logs", "g-fooled.txt")):
        row = re.match(r"(.*?) +before (\S.*?) +now \S.*? +off (\S+) (.*)", line)
        if row and row[2] == "silent":
            truth[row[1]] = float(row[3])
    cases = [(f"{name}, {count}", deck, f".hb {tone} {count}") for name, _, deck, tone, counts in fooled.every() for count in counts if f"{name}, {count}" in truth]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        said = list(pool.map(lambda case: ran(program, f"t\n{case[1]}{case[2]}\n.end\n")[1], cases))
    wrong = told = beside = 0
    for (name, _, _), text in zip(cases, said):
        warned = bool(SAYS.search(text))
        wrong, told, beside = wrong + (truth[name] > PARTED), told + (warned and truth[name] > PARTED), beside + (warned and truth[name] <= PARTED)
        if warned != (truth[name] > PARTED):
            print("MISSED " if truth[name] > PARTED else "TOLD BESIDE ", name, f"off {truth[name]:.1e}", (SAYS.search(text) or [""])[0])
    print(f"{len(cases)} silent in the log, {wrong} of them wrong; {told} of these are told, {beside} beside them")
    return told < 0.9 * wrong


CARD = re.compile(r"(?im)^\s*\.(hb|pss|hbac|hbnoise|pac|pnoise|sn|snnoise|snac|phasenoise|envelope)\b.*$")


def counted(program, text, beside):
    """The instructions of a run beside the file `beside`, its bytes and words, or None for what is refused."""
    perf = shutil.which("perf") or max(glob.glob("/nix/store/*/bin/perf"), key=os.path.getmtime)
    with tempfile.TemporaryDirectory() as folder:
        at = tempfile.NamedTemporaryFile("w", suffix=".cir", dir=folder, delete=False) if beside is None else None
        path = beside or at.name
        if at:
            at.write(text)
            at.close()
        told = subprocess.run([perf, "stat", "-x,", "-e", "instructions:u", "-o", f"{folder}/count", program, path, f"out={folder}/o.raw", "format=raw", "threads=1"], capture_output=True, text=True, timeout=1800, cwd=os.path.dirname(path))
        count = int(next(line for line in open(f"{folder}/count") if "instructions" in line).split(",")[0])
        raw = open(f"{folder}/o.raw", "rb").read() if os.path.exists(f"{folder}/o.raw") else b""
        return count, re.sub(rb"(?m)^Date:.*$", b"", raw), (told.stdout + told.stderr).replace(folder, "").replace(os.path.basename(path), "")


def decked(case):
    """Of one deck: the check's share of the analysis's own instructions, whether the answer has its bytes, whether there is one, and what is said now alone."""
    name, text, path = case
    before, program = sys.argv[2:4]
    old, new = counted(before, text, path), counted(program, text, path)
    # The reading and the operating point are not the analysis's; what a deck includes by its folder is read from there.
    whole = text if text is not None else open(path, errors="replace").read()
    bare = CARD.sub("", whole) + "\n.op\n" if path is None else None
    empty = counted(before, re.sub(r"(?im)^\.end\s*$", "", bare) + ".end\n", None)[0] if bare else 0
    if path:
        lines = re.sub(r"(?im)^\.end\s*$", "", CARD.sub("", whole)) + "\n.op\n.end\n"
        lines = re.sub(r"(?im)^(\s*\.(?:include|inc|lib)\s+[\"']?)(?!/)", lambda m: m[1] + os.path.dirname(path) + "/", lines)
        empty = counted(before, lines, None)[0]
    push = SAYS.search(new[2])
    return name, (new[0] - old[0]) / max(old[0] - empty, 1), old[1] == new[1], len(old[1]) > 300, push[0] if push else "", whole, old[0]


def decks():
    sys.argv[1:] = sys.argv[2:]
    import bytes as periodic  # noqa: PLC0415
    cases = list(periodic.every())
    sys.argv[1:] = ["decks", *sys.argv[1:]]
    with concurrent.futures.ThreadPoolExecutor(5) as pool:
        rows = list(pool.map(decked, cases))
    answered = [row for row in rows if row[3]]
    accused = 0
    for name, share, same, _, said, whole, _ in answered:
        if not same:
            print("OTHER BYTES", name)
        if said:
            card = CARD.search(whole)[0].strip()
            deck = re.sub(r"(?im)^\.end\s*$", "", CARD.sub("", whole.split("\n", 1)[1]))
            row = judged(sys.argv[3], deck, card)
            accused += not (row[1] is not None and row[1] > PARTED)
            print("told", name, said, "parts by", row[1], row[2])
    shares = sorted(row[1] for row in answered)
    print(f"{len(rows)} decks, {len(answered)} with an answer, {sum(not row[2] for row in rows)} with other bytes, {accused} accused that do not part")
    print(f"the check over the analysis itself: {statistics.median(shares):.3f} on the median, {shares[-1]:.3f} at most;", "the dearest:", ", ".join(f"{row[0]} {row[1]:.2f} of {row[6] / 1e6:.1f} M" for row in sorted(answered, key=lambda row: -row[1])[:6]))
    return accused > 0 or any(not row[2] for row in rows) or statistics.median(shares) > 0.25 or shares[-1] > 1


if __name__ == "__main__":
    what, program = sys.argv[1], sys.argv[2]
    if what == "list":
        sys.exit(listed(program))
    if what == "words":
        sys.exit(words(*sys.argv[2:4]))
    if what == "oneway":
        sys.exit(oneway(*sys.argv[2:4], int(sys.argv[4]), int(sys.argv[5])))
    if what == "hidden":
        sys.exit(hidden(program, int(sys.argv[3]), int(sys.argv[4])))
    if what == "arrays":
        sys.exit(arrays())
    if what == "decks":
        sys.exit(decks())
    if what == "drawn":
        seed, many = int(sys.argv[3]), int(sys.argv[4])
        rows, number = [], 0
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            while sum(row[2] is not None and row[2] > PARTED for row in rows) < many:
                drawn = [draw(k, seed) for k in range(number, number + 100)]
                rows += [(name, *row) for (name, *_), row in zip(drawn, pool.map(lambda one: judged(program, one[1], f".hb {one[2]} {one[3]}"), drawn))]
                number += 100
        sys.exit(tell(rows))
    if what == "pss":
        cases = {name: (deck, tone) for name, kind, deck, tone, _ in fooled.every() if kind != "P15"}
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            sys.exit(tell([(name, *row) for name, row in zip(cases, pool.map(lambda one: judged(program, one[0], f".pss {one[1]} 256"), cases.values()))]))
