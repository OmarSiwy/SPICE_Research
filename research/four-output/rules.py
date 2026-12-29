#!/usr/bin/env python3
"""How right the harmonics of `.four` are, by program, by step and by the rule that makes them from the points of a transient (line B of KILL.md).

Usage: rules.py <circuit-spice> <ngspice> [part of a name]    (needs numpy)
A line a circuit and step: the median node's error over its largest harmonic by today's rule and by three others, ours and ngspice's, and what the truth is sure to."""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(os.path.dirname(HERE), "balance"))
import decks  # noqa: E402

ORDERS, PERIODS = 10, 5
UNITS = {"meg": 1e6, "k": 1e3, "g": 1e9, "m": 1e-3, "u": 1e-6, "n": 1e-9, "p": 1e-12, "f": 1e-15}
GAUSS = np.polynomial.legendre.leggauss(5)
CAREFUL = ".options reltol=1e-6 vntol=1e-9 abstol=1e-15 chgtol=1e-18 trtol=1\n"


def number(text):
    found = re.match(r"([-+.0-9e]+?(?:e[-+]?\d+)?)(meg|[kgmunpf])?[a-z]*$", text.lower())
    return float(found[1]) * UNITS.get(found[2], 1)


def read_raw(path):
    """The columns' names and the points of a transient in a binary raw file."""
    data = open(path, "rb").read()
    at = data.find(b"Transient Analysis")
    while at >= 0:
        body = data.index(b"Binary:\n", at) + 8
        head = data[at:body].decode(errors="replace")
        width, points = (int(re.search(rf"No\. {what}:\s*(\d+)", head)[1]) for what in ("Variables", "Points"))
        names = [line.split()[1].lower() for line in head.split("Variables:\n")[1].split("\n")[:width]]
        return names, np.frombuffer(data, dtype=float, count=width * points, offset=body).reshape(points, width)
    raise ValueError("no transient in the file")


def transient(program, deck, step, end, options="", limit=900):
    with tempfile.TemporaryDirectory() as folder:
        path = f"{folder}/d.cir"
        with open(path, "w") as file:
            file.write(f"trial\n{deck}{options}.tran {step:.12g} {end:.12g} 0 {step:.12g}\n.end\n")
        is_ng = os.path.basename(program) == "ngspice"
        command = [program, "-b", "-r", f"{folder}/o.raw", path] if is_ng else [program, path, f"out={folder}/o.raw", "format=raw", "threads=1"]
        subprocess.run(command, capture_output=True, timeout=limit, cwd=folder)
        names, rows = read_raw(f"{folder}/o.raw")
    keep = np.concatenate([[True], np.diff(rows[:, 0]) > 0])
    rows = rows[keep]
    if rows[-1, 0] < end * (1 - 1e-6):
        raise ValueError("ended early")
    return {name: at for at, name in enumerate(names) if name.startswith("v(") or "(" not in name and at and "#" not in name}, rows


def corners(deck, end):
    """Every moment at which a pulse of the deck turns."""
    found = [0.0]
    for card in re.findall(r"pulse\s*\(([^)]*)\)", deck, re.I):
        low, high, delay, rise, fall, width, period, *_ = [number(word) for word in re.split(r"[\s,]+", card.strip())] + [0] * 7
        turns = np.cumsum([delay, rise, width, fall])
        for count in range(int(end / period) + 1 if period > 0 else 1):
            found += list(turns + count * period)
    return np.unique(np.array(found))


def last_period(rows, period):
    """The points of the last period, with the ones just outside."""
    start = rows[-1, 0] - period
    first = max(0, np.searchsorted(rows[:, 0], start, side="right") - 3)
    return rows[first:, 0], rows[first:], start


def slopes(time, values, turns):
    """A slope at both ends of every step, by the parabola through a point and its neighbours that lie on the same side of every corner."""
    count = len(time)
    is_corner = np.zeros(count, bool)
    for turn in turns:
        near = np.searchsorted(time, turn)
        for at in (near - 1, near):
            if 0 <= at < count and abs(time[at] - turn) <= 1e-9 * (time[-1] - time[0]):
                is_corner[at] = True
    h = np.diff(time)
    d = np.diff(values, axis=0) / h[:, None]
    middle = np.empty_like(values)
    middle[1:-1] = (d[:-1] * h[1:, None] + d[1:] * h[:-1, None]) / (h[:-1] + h[1:])[:, None]
    left, right = middle.copy(), middle.copy()    # as the end of the step before it, and as the start of the step behind it
    for at in range(count):
        if 0 < at < count - 1 and not is_corner[at]:
            continue
        # One-sided, by the next step's middle slope where that is on this side.
        if at < count - 1:
            smooth = at + 2 < count and not is_corner[at + 1]
            right[at] = d[at] + (d[at] - d[at + 1]) * h[at] / (h[at] + h[at + 1]) if smooth else d[at]
        if at > 0:
            smooth = at - 2 >= 0 and not is_corner[at - 1]
            left[at] = d[at - 1] + (d[at - 1] - d[at - 2]) * h[at - 1] / (h[at - 1] + h[at - 2]) if smooth else d[at - 1]
    return right[:-1], left[1:]


def bends(time, values, turns):
    """A curvature a step: of the three points about each of its ends, none across a corner; their mean where they agree, the smaller where they are far apart, none where their signs differ."""
    count = len(time)
    h = np.diff(time)
    d = np.diff(values, axis=0) / h[:, None]
    at = np.full_like(values, np.nan)
    at[1:-1] = 2 * np.diff(d, axis=0) / (h[:-1] + h[1:])[:, None]
    near = np.searchsorted(time, turns)
    for moved in (near - 1, near):
        inside = (moved >= 0) & (moved < count)
        on = moved[inside][abs(time[moved[inside]] - np.asarray(turns)[inside]) <= 1e-9 * (time[-1] - time[0])]
        at[on] = np.nan
    one, other = at[:-1], at[1:]
    one, other = np.where(np.isnan(one), other, one), np.where(np.isnan(other), one, other)
    small, large = np.minimum(abs(one), abs(other)), np.maximum(abs(one), abs(other))
    size = np.where(large <= 4 * small, (small + large) / 2, small)
    return np.nan_to_num(np.where(one * other > 0, np.sign(one) * size, 0.0))


def curve(time, values, times, turns=None, bend=False):
    """The values at `times` along the lines, or along the cubics where the corners are given, or along the lines with a bend on them."""
    step = np.clip(np.searchsorted(time, times, side="right") - 1, 0, len(time) - 2)
    h = (time[step + 1] - time[step])[:, None]
    s = (times - time[step])[:, None] / h
    low, high = values[step], values[step + 1]
    if turns is None:
        return low + (high - low) * s
    if bend:
        return low + (high - low) * s - bends(time, values, turns)[step] / 2 * h * h * s * (1 - s)
    from_, to = slopes(time, values, turns)
    a, b = from_[step] * h, to[step] * h
    return low * (1 + 2 * s) * (1 - s) ** 2 + high * s * s * (3 - 2 * s) + a * s * (1 - s) ** 2 - b * s * s * (1 - s)


def harmonics(rows, period, how, turns):
    """The harmonics 0 to 9 of every column, complex, by a rule."""
    time, values, start = last_period(rows, period)
    cubic = turns if "cubic" in how or "bend" in how else None
    if "200" in how:
        times, weights = start + period * np.arange(200) / 200, np.full(200, 1 / 200)
    else:
        ends = np.concatenate([[start], time[time > start * (1 + 1e-15)]])
        middle, half = (ends[1:] + ends[:-1]) / 2, (ends[1:] - ends[:-1]) / 2
        times, weights = (middle[:, None] + half[:, None] * GAUSS[0]).ravel(), (half[:, None] * GAUSS[1]).ravel() / period
    at = curve(time, values, times, cubic, "bend" in how)
    turn = np.exp(-2j * np.pi * np.outer(np.arange(ORDERS), (times - start) / period))
    found = (turn * weights) @ at
    found[1:] *= 2
    return found


RULES = ["lines, 200", "lines, integral", "cubic, 200", "cubic, integral", "bend, integral"]


def error(found, truth, shared):
    """The error of every node over its largest harmonic."""
    return np.array([np.sqrt((abs(found[one] - truth[one]) ** 2).sum()) / abs(truth[one][1:]).max() for one in shared])


def by_name(names, table):
    return {name if name.startswith("v(") else f"v({name})": table[:, at] for name, at in names.items()}


def judge(case):
    name, kind, deck, tone, _ = case
    period = 1 / number(tone)
    turns = corners(deck, PERIODS * period)
    truths, careful = [], None
    for program in sys.argv[1:3]:
        try:
            names, rows = transient(program, deck, period / 3200, PERIODS * period, CAREFUL)
            truths.append(by_name(names, harmonics(rows, period, "cubic, integral", turns)))
            careful = careful or (names, rows)
        except Exception as why:  # noqa: BLE001
            truths.append(None)
            sys.stderr.write(f"{name}: {os.path.basename(program)} careful: {why!r}\n")
    if truths[0] is None:
        return []
    truth, (fine_names, fine) = truths[0], careful
    shared = [one for one, own in truth.items() if abs(own[1:]).max() > 5e-4 and (truths[1] is None or one in truths[1])]
    if not shared:
        return []
    # Both programs step alike, so what the step itself leaves is asked of twice the step: a third of the distance.
    names, rows = transient(sys.argv[1], deck, period / 1600, PERIODS * period, CAREFUL)
    coarse = by_name(names, harmonics(rows, period, "cubic, integral", turns))
    sure = max(np.median(error(truths[1], truth, shared)) if truths[1] else float("nan"), np.median(error(coarse, truth, shared)) / 3)
    lines = []
    for steps in (50, 100, 200):
        for program in sys.argv[1:3]:
            try:
                names, rows = transient(program, deck, period / steps, PERIODS * period)
            except Exception as why:  # noqa: BLE001
                sys.stderr.write(f"{name}: {os.path.basename(program)} {steps}: {why!r}\n")
                continue
            errors = [error(by_name(names, harmonics(rows, period, rule, turns)), truth, shared) for rule in RULES]
            who = "ngspice" if "ngspice" in os.path.basename(program) else "ours"
            lines.append((name, kind, steps, who, len(rows), sure, *(float(np.median(one)) for one in errors), *(float(one.max()) for one in errors)))
            if who == "ours":
                # The careful wave at this run's own points: what is left is the rule's own error.
                exact = curve(fine[:, 0], fine, rows[:, 0], turns)
                exact[:, 0] = rows[:, 0]
                errors = [error(by_name(fine_names, harmonics(exact, period, rule, turns)), truth, shared) for rule in RULES]
                lines.append((name, kind, steps, "rule", len(rows), sure, *(float(np.median(one)) for one in errors), *(float(one.max()) for one in errors)))
    return lines


if __name__ == "__main__":
    chosen, seen = [], set()
    for case in decks.every():
        circuit = case[0].rsplit(",", 1)[0] if re.search(r", \d+$", case[0]) and "Gilbert cells" not in case[0] else case[0]
        if case[1] == "oscillator" or case[3].startswith("v(") or circuit in seen or len(sys.argv) > 3 and sys.argv[3] not in circuit:
            continue
        seen.add(circuit)
        chosen.append((circuit, *case[1:]))
    print("circuit\tkind\tsteps\tprogram\tpoints\tsure\t" + "\t".join(f"median {rule}" for rule in RULES) + "\t" + "\t".join(f"worst {rule}" for rule in RULES), flush=True)
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        for lines in pool.map(judge, chosen):
            for line in lines:
                print("\t".join(f"{one:.3e}" if isinstance(one, float) else str(one) for one in line), flush=True)
