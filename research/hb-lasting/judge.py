#!/usr/bin/env python3
"""Does `.hb` or `.pss` say of a period that does not last that it does not, and of no other? The lines are KILL.md's (DECISIONS P25).

Usage: python3 judge.py list <program>                 the answers of ../balance-next/logs/g-fooled.txt that are silent there and wrong
       python3 judge.py drawn <program> <seed> <many>  circuits drawn until <many> that the check of P15 lets pass have parted; those that come back are counted beside
       python3 judge.py pss <program>                  the list's circuits by `.pss` of 256 steps
       python3 judge.py decks <main> <program>         the periodic decks of ../balance-next/bytes.py: who is warned, and what the check costs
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
SAYS = re.compile(r"no circuit keeps it: a small push of (.*?) grows (over a million|[0-9.]+) times in a period(, turned over)?")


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
        sys.argv[5:6] = [str(seed)]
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
