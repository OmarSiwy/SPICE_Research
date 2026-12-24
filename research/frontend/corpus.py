#!/usr/bin/env python3
"""The netlist reader over a corpus of decks whose answers are known: every deck read and run, and one line each
saying whether it passed, was refused and why, or answered wrong.

Usage: python3 -I corpus.py <frontend-driver> <corpus/tests/netlist> [out=<tsv>] [<part of a deck's path>...]
A deck `<stem>.sp` has its oracle in `<stem>.expected.json` (Scouren/Conformance-Suite): plots by name, columns
with their values and tolerances, matched row by row, at selected rows, at points of an axis or in any order.
Verdicts: `pass`, every column of every plot within its tolerance; `refused`, with the reader's first sentence;
`wrong`, with the first column that is off; `failed`, the run did not complete; `crashed`; `unjudged`, the oracle
is one this script does not read (`checks`). A deck that must be refused passes when it is.
"""
import collections
import concurrent.futures
import glob
import json
import math
import os
import struct
import subprocess
import sys
import tempfile


def plots_of(data):
    """The plots of a binary raw file: name, columns, rows of complex values."""
    plots, at = [], 0
    while at < len(data):
        end = data.index(b"Binary:\n", at) + 8
        head = data[at:end].decode(errors="replace").splitlines()
        fields = dict(line.split(":", 1) for line in head if ":" in line and not line.startswith("\t"))
        count, rows = int(fields["No. Variables"]), int(fields["No. Points"])
        both = "complex" in fields["Flags"].lower()
        names = [line.split("\t")[2].lower() for line in head if line.startswith("\t")]
        width = count * (2 if both else 1)
        values = struct.unpack_from(f"<{width * rows}d", data, end)
        table = [[complex(values[r * width + 2 * c], values[r * width + 2 * c + 1]) if both else complex(values[r * width + c]) for c in range(count)] for r in range(rows)]
        plots.append((fields["Plotname"].strip(), names, table))
        at = end + 8 * width * rows
    return plots


def close(got, want, rtol, atol):
    return math.isfinite(got.real) and math.isfinite(got.imag) and abs(got - want) <= atol + rtol * abs(want)


def value(wanted):
    return complex(*wanted) if isinstance(wanted, list) else complex(wanted)


def column(names, name):
    name = name.lower()
    # ngspice's raw file puts what is no node's voltage in `v()` too; ESpice calls two impedances resistances.
    inside = name[2:-1] if name.startswith(("v(", "i(")) and name.endswith(")") else name
    for spelling in (name, f"v({name})", f"i({name.removesuffix('#branch')})", inside):
        if spelling in names:
            return names.index(spelling)
    ends = {"input_resistance": "#input_impedance", "output_resistance": "output_impedance_at_"}.get(name)
    return next((k for k, known in enumerate(names) if ends and ends in known), None)


def roots(plot, start):
    """The core's poles or zeros: one row, a column a root."""
    return [value for name, value in zip(plot[1], plot[2][0] if plot[2] else []) if name.startswith(start)]


def unlike(wanted, found, told):
    """What is wrong with the roots `found`, in any order, or None."""
    left = list(found)
    for one in map(value, wanted):
        hit = next((r for r in left if close(r, one, told["rtol"], told["atol"])), None)
        if hit is None:
            return f"no root at {one}: {found}"
        left.remove(hit)
    return f"roots nobody expects: {left}" if left else None


def at_axis(table, axis, col, x):
    """Column `col` at `x` of the axis, on the line between its neighbours."""
    for before, after in zip(table, table[1:]):
        low, high = before[axis].real, after[axis].real
        if low <= x <= high:
            return before[col] + (after[col] - before[col]) * ((x - low) / (high - low) if high > low else 0)
    ends = [row[col] for row in table if abs(row[axis].real - x) <= 1e-9 * abs(x)]
    return ends[0] if ends else complex(math.nan)


def judge(want, plot):
    """What is wrong with `plot`, or None."""
    names, table = plot[1], plot[2]
    axis = want.get("axis")
    if set(want["columns"]) == {"pole"}:
        return unlike(want["columns"]["pole"]["values"], roots(plot, "pole("), want["columns"]["pole"])
    if want.get("row_count") not in (None, len(table)):
        return f"{len(table)} rows, not {want['row_count']}"
    along = column(names, axis["name"]) if axis else None
    if axis and along is None:
        return f"no column {axis['name']}"
    columns = {}
    for name, told in want["columns"].items():
        columns[name] = column(names, name)
        if columns[name] is None:
            return f"no column {name}"
    if want["match"] == "unordered":
        left = list(range(len(table)))
        for row in range(len(next(iter(want["columns"].values()))["values"])):
            hit = next((r for r in left if all(close(table[r][columns[n]], value(t["values"][row]), t["rtol"], t["atol"]) for n, t in want["columns"].items())), None)
            if hit is None:
                return f"no row like expected row {row}"
            left.remove(hit)
        return None
    rows = want.get("row_indices") if want["match"] == "selected_rows" else None
    if axis and want["match"] != "samples":
        for k, x in enumerate(axis["values"]):
            row = rows[k] if rows else k
            # ngspice adds its step up, point by point, and strays; the core multiplies.
            stray = 1e-9 * max(abs(v) for v in axis["values"])
            if row >= len(table) or not close(table[row][along], complex(x), axis["rtol"], axis["atol"] + stray):
                return f"row {row} is not at {axis['name']}={x}"
    for name, told in want["columns"].items():
        for k, wanted in enumerate(told["values"]):
            if want["match"] == "samples":
                got = at_axis(table, along, columns[name], axis["values"][k])
            else:
                row = rows[k] if rows else k
                if row >= len(table):
                    return f"{len(table)} rows, and one numbered {row} wanted"
                got = table[row][columns[name]]
            if told.get("magnitude"):
                got = complex(abs(got))
            if not close(got, value(wanted), told["rtol"], told["atol"]):
                return f"{name}[{k}] = {got.real:.9g}{f'{got.imag:+.9g}j' if got.imag else ''}, not {wanted}"
    return None


def verdict(driver, deck):
    expect = json.load(open(deck[:-3] + ".expected.json"))["expect"]
    with tempfile.TemporaryDirectory() as work:
        raw = os.path.join(work, "raw")
        try:
            done = subprocess.run([driver, os.path.basename(deck), f"run={raw}"], capture_output=True, text=True, errors="replace", timeout=120, cwd=os.path.dirname(deck))
        except subprocess.TimeoutExpired:
            return "failed", "120 seconds"
        said = [line.split(": refused: ", 1)[1] for line in done.stdout.splitlines() if ": refused: " in line]
        if done.returncode == 2:
            return ("pass" if expect["status"] == "error" else "refused"), said[0]
        if done.returncode != 0:
            return "crashed", (done.stderr.strip().splitlines() or ["?"])[0][:200]
        states = [line for line in done.stdout.splitlines() if ", refused: " in line or line.startswith(("failed", "not_converged", "cancelled"))]
        if expect["status"] == "error":
            return ("pass" if states else "wrong"), "" if states else "accepted, and it must be refused"
        if states:
            return "failed", states[0][:200]
        plots = plots_of(open(raw, "rb").read())
        for want in expect.get("plots", []):
            found = next((p for p in plots if p[0].lower() == want["name"].lower()), None)
            if found is None:
                return "wrong", f"no plot '{want['name']}'"
            plots.remove(found)
            wrong = judge(want, found)
            if wrong:
                return "wrong", f"{want['name']}: {wrong}"
        for check in expect.get("checks", []):
            if check["kind"] == "pole_zero_sets":
                found = next((p for p in plots if p[0].lower() == check["plot"].lower()), (None, [], []))
                wrong = unlike(check["poles"], roots(found, "pole("), check) or unlike(check["zeros"], roots(found, "zero("), check)
                if wrong:
                    return "wrong", wrong
                continue
            if check["kind"] != "measure":
                return "unjudged", check["kind"]
            line = next((line for line in done.stdout.splitlines() if line.lower().split("=")[0].strip() == check["name"].lower()), None)
            if line is None:
                return "wrong", f"no measurement {check['name']}"
            printed = line.split("=")[1].split()[0]
            half = 0.5 * 10 ** (float(printed.split("e")[1]) - len(printed.split("e")[0].split(".")[1])) if "e" in printed else 0
            if not close(complex(float(printed)), complex(check["value"]), check["rtol"], check["atol"] + half):
                return "wrong", f"{check['name']} = {printed}, not {check['value']}"
        return "pass", ""


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    driver, root = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    out = next((a[4:] for a in sys.argv[3:] if a.startswith("out=")), None)
    parts = [a for a in sys.argv[3:] if not a.startswith("out=")]
    decks = sorted(d for d in glob.glob(os.path.join(root, "**", "*.sp"), recursive=True) if os.path.exists(d[:-3] + ".expected.json"))
    decks = [d for d in decks if not parts or any(p in d for p in parts)]
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        verdicts = list(pool.map(lambda deck: verdict(driver, deck), decks))
    lines = [f"{state}\t{os.path.relpath(deck, root)}\t{why}" for deck, (state, why) in zip(decks, verdicts)]
    if out:
        open(out, "w").write("\n".join(lines) + "\n")
    else:
        print("\n".join(lines))
    print(collections.Counter(state for state, _ in verdicts).most_common(), file=sys.stderr)


if __name__ == "__main__":
    main()
