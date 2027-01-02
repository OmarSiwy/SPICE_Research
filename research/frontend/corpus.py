#!/usr/bin/env python3
"""The netlist reader over a corpus of decks whose answers are known: every deck read and run, and one line each
saying whether it passed, was refused and why, or answered wrong.

Usage: python3 -I corpus.py <circuit-spice> <corpus/tests/netlist> [out=<tsv>] [known=<tsv>] [ngspice=<ngspice 47>] [<part of a deck's path>...]
`known` is an earlier run's `out` (verdicts.tsv beside this script): every verdict that changed is printed, and the
script ends with 1 where one is worse than it was, by `WORTH`, where a wrong one is wrong elsewhere or by another
tolerance or more (`moved`), or a deck listed there is not in the corpus.
With `ngspice` every wrong deck is run there too, and where that answers as we do the verdict is `other`: the oracle
is another program's or another release's. A run without it takes that verdict from `known`, unless the answer moved.
A deck `<stem>.sp` has its oracle in `<stem>.expected.json` (Scouren/Conformance-Suite): plots by name, columns
with their values and tolerances, matched row by row, at selected rows, at points of an axis or in any order.
Our program runs a transient's deck on ngspice's steps (`on_ngspices_steps`), ngspice the deck as it is.
Verdicts: `pass`, every column of every plot within its tolerance; `refused`, with the reader's first sentence or the engine's;
`wrong`, with the first column that is off; `failed`, the run did not complete; `crashed`; `unjudged`, the oracle
is one this script does not read (`checks`). A deck that must be refused passes when it is.
"""
import array
import bisect
import collections
import concurrent.futures
import glob
import json
import math
import os
import re
import statistics
import subprocess
import sys
import tempfile


class Table:
    """The values of a plot; one becomes a Python number where it is asked for."""

    def __init__(self, values, columns, rows, both):
        self.values, self.columns, self.rows, self.both = values, columns, rows, both

    def __len__(self):
        return self.rows

    def at(self, row, column):
        k = row * self.columns + column
        return complex(self.values[2 * k], self.values[2 * k + 1]) if self.both else complex(self.values[k])


def plots_of(data):
    """The plots of a binary raw file: name, columns, `Table`."""
    plots, at = [], 0
    while at < len(data):
        end = data.index(b"Binary:\n", at) + 8
        head = data[at:end].decode(errors="replace").splitlines()
        fields = dict(line.split(":", 1) for line in head if ":" in line and not line.startswith("\t"))
        count, rows = int(fields["No. Variables"]), int(fields["No. Points"])
        both = "complex" in fields["Flags"].lower()
        names = [line.split("\t")[2].lower() for line in head if line.startswith("\t")]
        width = count * (2 if both else 1)
        plots.append((fields["Plotname"].strip(), names, Table(array.array("d", data[end:end + 8 * width * rows]), count, rows, both)))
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
    # Of a Y's two currents ngspice's file calls each `i(y1)`; the first is the one that is found by that name.
    for spelling in (name, f"v({name})", f"i({name.removesuffix('#branch')})", inside, f"{inside}#branch1"):
        if spelling in names:
            return names.index(spelling)
    # ESpice's names about a period: `tf_h-1` is the output's sideband, and a density is ours squared (`judge`).
    if name.startswith("tf_h") and f"v(out)_{name[3:]}" in names:
        return names.index(f"v(out)_{name[3:]}")
    if name in ("pnoise_density", "hbnoise_density") and "onoise_spectrum" in names:
        return names.index("onoise_spectrum")
    ends = {"input_resistance": "#input_impedance", "output_resistance": "output_impedance_at_"}.get(name)
    return next((k for k, known in enumerate(names) if ends and ends in known), None)


def roots(plot, start):
    """The core's poles or zeros: one row, a column a root."""
    return [value for name, value in ((name, plot[2].at(0, k)) for k, name in enumerate(plot[1]) if plot[2]) if name.startswith(start)]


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
    """Column `col` at `x` of the axis, which rises, on the line between its neighbours."""
    after = bisect.bisect_left(range(len(table)), x, key=lambda row: table.at(row, axis).real)
    if 0 < after < len(table):
        low, high = table.at(after - 1, axis).real, table.at(after, axis).real
        one, two = table.at(after - 1, col), table.at(after, col)
        return one + (two - one) * ((x - low) / (high - low))
    end = min(after, len(table) - 1)
    return table.at(end, col) if len(table) > 0 and abs(table.at(end, axis).real - x) <= 1e-9 * abs(x) else complex(math.nan)


def judge(want, plot, theirs=None):
    """What is wrong with `plot`, or None. With `theirs`, ngspice's plot, that one's values take the oracle's place."""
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
            hit = next((r for r in left if all(close(table.at(r, columns[n]), value(t["values"][row]), t["rtol"], t["atol"]) for n, t in want["columns"].items())), None)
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
            if row >= len(table) or not close(table.at(row, along), complex(x), axis["rtol"], axis["atol"] + stray):
                return f"row {row} is not at {axis['name']}={x}"
    for name, told in want["columns"].items():
        for k, wanted in enumerate(told["values"]):
            if want["match"] == "samples":
                got = at_axis(table, along, columns[name], axis["values"][k])
            else:
                row = rows[k] if rows else k
                if row >= len(table):
                    return f"{len(table)} rows, and one numbered {row} wanted"
                got = table.at(row, columns[name])
            if told.get("magnitude"):
                got = complex(abs(got))
            elif plot[0].lower() == "harmonic balance" and not isinstance(wanted, list):
                # Written as a size, with the mean's own sign.
                got = complex(abs(got) if (rows[k] if rows else k) else got.real)
            elif name in ("pnoise_density", "hbnoise_density"):
                got = got * got
            if theirs is not None:
                col = column(theirs[1], name)
                row = rows[k] if rows else k
                if col is None or want["match"] != "samples" and row >= len(theirs[2]):
                    return "not in ngspice's answer"
                wanted = at_axis(theirs[2], column(theirs[1], axis["name"]), col, axis["values"][k]) if want["match"] == "samples" else theirs[2].at(row, col)
            if not close(got, value(wanted), told["rtol"], told["atol"]):
                return f"{name}[{k}] = {got.real:.9g}{f'{got.imag:+.9g}j' if got.imag else ''}, not {wanted}{far(got, value(wanted), told)}"
    return None


def swings(plot, told):
    """What is wrong with the period or the swing of a wave in a window of time, or None: the mean time between rises through a level, on the line between points."""
    col = column(plot[1], told["column"]) if plot else None
    if col is None:
        return f"no column {told['column']}"
    low, high = told["time_window"]
    wave = [(plot[2].at(row, 0).real, plot[2].at(row, col).real) for row in range(len(plot[2]))]
    rises = [t + (u - t) * (told["level"] - v) / (w - v) for (t, v), (u, w) in zip(wave, wave[1:]) if v < told["level"] <= w]
    rises = [t for t in rises if low <= t <= high]
    if len(rises) < 2:
        return f"{told['column']} does not swing through {told['level']}"
    period, inside = (rises[-1] - rises[0]) / (len(rises) - 1), [v for t, v in wave if low <= t <= high]
    for name, got in (("period", period), ("swing", max(inside) - min(inside))):
        if not abs(got / told[name] - 1) <= told[f"{name}_rtol"]:
            return f"{told['column']}: {name} = {got:.9g}, not {told[name]}"
    return None


def far(got, wanted, told):
    """How many of its tolerances `got` is off, for `moved` to read."""
    allowed = told["atol"] + told["rtol"] * abs(wanted)
    return f", {abs(got - wanted) / allowed if allowed else math.inf:.6g} tolerances off"


def moved(before, after):
    """Whether two reasons of a wrong deck are of two answers: another place, or a tolerance apart."""
    sides = []
    for why in (before, after):
        why = why.split("; ")[0]
        place, _, rest = why.partition(" = ")
        off = re.search(r"([\d.e+-]+|inf|nan) tolerances off", rest)
        sides.append((place, float(off[1]) if off else None))
    (one, a), (two, b) = sides
    return one != two or (a is None) != (b is None) or a is not None and not (a == b or math.isnan(a) and math.isnan(b) or abs(a - b) <= 1)


def on_ngspices_steps(deck, work):
    """The deck to run in its folder: a transient's with `trtol=7` in its second line, in `work`, for the oracle's rows are ngspice's points
    and a deck that names no `trtol` has steps of our own (docs/DECISIONS.md SC28). Any other, and one that names it, as it is."""
    text = open(deck, encoding="latin1").read()
    if not re.search(r"(?im)^\s*\.tran\b", text) or re.search(r"(?i)\btrtol\b", text):
        return os.path.basename(deck)
    folder = os.path.dirname(os.path.abspath(deck))
    title, _, rest = text.partition("\n")
    rest = re.sub(r"[\w.+-]+(?:/[\w.+-]+)+", lambda m: os.path.join(folder, m[0]) if os.path.isfile(os.path.join(folder, m[0])) else m[0], rest)
    path = os.path.join(work, os.path.basename(deck))
    with open(path, "w", encoding="latin1") as out:
        out.write(f"{title}\n.options trtol=7\n{rest}")
    return path


def as_ngspice(ngspice, deck, spice):
    """Whether ngspice, asked the deck of a wrong verdict, answers as we do."""
    expect = json.load(open(deck[:-3] + ".expected.json"))["expect"]
    with tempfile.TemporaryDirectory() as work:
        ours, theirs = os.path.join(work, "ours"), os.path.join(work, "theirs")
        try:
            mine = subprocess.run([spice, on_ngspices_steps(deck, work), f"out={ours}", "format=raw", "threads=1"], capture_output=True, text=True, errors="replace", timeout=120, cwd=os.path.dirname(deck))
            told = subprocess.run([ngspice, "-b", "-r", theirs, os.path.basename(deck)], capture_output=True, text=True, errors="replace", timeout=120, cwd=os.path.dirname(deck), stdin=subprocess.DEVNULL)
            a, b = plots_of(open(ours, "rb").read()), plots_of(open(theirs, "rb").read())
        except (subprocess.TimeoutExpired, OSError, ValueError, KeyError, IndexError):
            return False
        if not a or not b or not len(b[0][2]):
            return False
        if expect["status"] == "error":
            # Both took it: they agree where the last point of every column does.
            one, two = a[0], b[0]
            pairs = [(one[2].at(len(one[2]) - 1, k), two[2].at(len(two[2]) - 1, column(two[1], n))) for k, n in enumerate(one[1]) if column(two[1], n) is not None]
            return bool(pairs) and all(close(x, y, 1e-3, 1e-9) for x, y in pairs)
        for want in expect.get("plots", []):
            # A plot of a `.temp` list or a `.step` has its value in its name, which ngspice's has not.
            pair = [next((p for p in plots if p[0].lower().split(" (")[0] == want["name"].lower().split(" (")[0]), None) for plots in (a, b)]
            if pair == [None, None]:
                continue
            if None in pair:
                return False
            # A column neither prints is not asked of either.
            both = [n for n in want["columns"] if column(pair[0][1], n) is not None or column(pair[1][1], n) is not None]
            if judge({**want, "columns": {n: want["columns"][n] for n in both}}, pair[0], pair[1]):
                return False
            a.remove(pair[0]), b.remove(pair[1])
        for check in expect.get("checks", []):
            if check["kind"] != "measure":
                return False
            found = [next((float(l.split("=")[1].split()[0]) for l in t.stdout.splitlines() if l.lower().split("=")[0].strip() == check["name"].lower()), math.nan) for t in (mine, told)]
            if not close(complex(found[0]), complex(found[1]), max(check["rtol"], 1e-5), check["atol"]):
                return False
        return True


def verdict(spice, deck):
    expect = json.load(open(deck[:-3] + ".expected.json"))["expect"]
    with tempfile.TemporaryDirectory() as work:
        raw = os.path.join(work, "raw")
        try:
            done = subprocess.run([spice, on_ngspices_steps(deck, work), f"out={raw}", "format=raw", "threads=1"], capture_output=True, text=True, errors="replace", timeout=120, cwd=os.path.dirname(deck))
        except subprocess.TimeoutExpired:
            return "failed", "120 seconds"
        said = [line.split(": refused: ", 1)[1] for line in done.stderr.splitlines() if ": refused: " in line]
        if done.returncode == 2:
            return ("pass" if expect["status"] == "error" else "refused"), (said or done.stderr.splitlines() or ["?"])[0][:200]
        if done.returncode not in (0, 1):
            return "crashed", (done.stderr.strip().splitlines() or ["?"])[0][:200]
        states = [line for line in done.stdout.splitlines() if "NOT COMPLETE" in line]
        if expect["status"] == "error":
            return ("pass" if states else "wrong"), "" if states else "accepted, and it must be refused"
        if states:
            # An analysis the engine refuses by name, such as harmonic balance with a line, says why below its plots.
            told = [line.split("refused: ", 1)[1] for line in done.stdout.splitlines() if line.startswith("refused: ")]
            return ("refused", told[0][:200]) if told and all(line.endswith(" 0 points") for line in states) else ("failed", states[0][:200])
        plots = plots_of(open(raw, "rb").read())
        every = list(plots)
        for want in expect.get("plots", []):
            found = next((p for p in plots if p[0].lower() == want["name"].lower()), None)
            if found is None:
                return "wrong", f"no plot '{want['name']}'"
            plots.remove(found)
            wrong = judge(want, found)
            if wrong:
                # A quantity inside a device: the reader said it does not give it.
                told = (wrong.startswith("no column @") or want["name"] == "Sensitivity Analysis" and wrong.startswith("no column ")) and "is not given" in done.stderr
                return "refused" if told else "wrong", f"{want['name']}: {wrong}"
        for check in expect.get("checks", []):
            if check["kind"] == "pole_zero_sets":
                found = next((p for p in plots if p[0].lower() == check["plot"].lower()), (None, [], []))
                wrong = unlike(check["poles"], roots(found, "pole("), check) or unlike(check["zeros"], roots(found, "zero("), check)
                if wrong:
                    return "wrong", wrong
                continue
            if check["kind"] == "selected_values":
                found = next((p for p in every if p[0].lower() == check["plot"].lower()), None)
                along, col = (column(found[1], check[key]) if found else None for key in ("axis", "column"))
                if along is None or col is None:
                    return "wrong", f"no {check['column']} over {check['axis']}"
                turn = check.get("period") or math.inf
                for x, wanted in zip(check["coordinates"], check["values"]):
                    off = abs(at_axis(found[2], along, col, x).real - wanted) % turn
                    if not min(off, turn - off) <= check["atol"]:
                        return "wrong", f"{check['column']} at {x} is off by {min(off, turn - off):.3g}"
                continue
            if check["kind"] == "fourier_thd":
                found = next((p for p in every if p[0].lower() == "total harmonic distortion in percent"), None)
                if found is None or not check["percent_min"] <= found[2].at(0, 0).real <= check["percent_max"]:
                    return "wrong", "the distortion"
                continue
            if check["kind"] == "sample_moments":
                found = next((p for p in every if p[0].lower() == check["plot"].lower()), None)
                col = column(found[1], check["column"]) if found else None
                if col is None or len(found[2]) != check["row_count"]:
                    return "wrong", f"no {check['row_count']} rows of {check['column']}"
                values = [found[2].at(row, col).real for row in range(len(found[2]))]
                mean, sigma = statistics.fmean(values), statistics.stdev(values)
                if not (check["mean_min"] <= mean <= check["mean_max"] and check["stddev_min"] <= sigma <= check["stddev_max"]):
                    return "wrong", f"{check['column']} has a mean of {mean:.4g} and a sigma of {sigma:.4g}"
                continue
            if check["kind"] == "repeatability":
                subprocess.run([spice, on_ngspices_steps(deck, work), f"out={raw}", "format=raw", "evaluate=cpu"], capture_output=True, cwd=os.path.dirname(deck))
                if [p[2].values for p in every] != [p[2].values for p in plots_of(open(raw, "rb").read())]:
                    return "wrong", "a second run has other numbers"
                continue
            if check["kind"] == "axis_bounds":
                table = next((p[2] for p in every if p[0].lower() == check["plot"].lower()), None)
                if not table or not check["minimum"] <= table.at(0, 0).real <= table.at(len(table) - 1, 0).real <= check["maximum"] * (1 + 1e-9):
                    return "wrong", f"{check['axis']} leaves {check['minimum']} to {check['maximum']}"
                continue
            if check["kind"] == "oscillation":
                off = swings(next((p for p in every if p[0].lower() == check["plot"].lower()), None), check)
                if off:
                    return "wrong", off
                continue
            if check["kind"] == "stderr_line":
                # What ESpice says of its own way; the curve above is judged.
                continue
            if check["kind"] != "measure":
                return "unjudged", check["kind"]
            line = next((line for line in done.stdout.splitlines() if line.lower().split("=")[0].strip() == check["name"].lower()), None)
            if line is None:
                return "wrong", f"no measurement {check['name']}"
            printed = line.split("=")[1].split()[0]
            half = 0.5 * 10 ** (float(printed.split("e")[1]) - len(printed.split("e")[0].split(".")[1])) if "e" in printed else 0
            if not close(complex(float(printed)), complex(check["value"]), check["rtol"], check["atol"] + half):
                return "wrong", f"{check['name']} = {printed}, not {check['value']}{far(complex(float(printed)), complex(check['value']), check)}"
        return "pass", ""


# An answer that is off is worse than none, and none is worse than the right one.
WORTH = {"pass": 2, "other": 2, "refused": 1, "failed": 1, "unjudged": 1, "wrong": 0, "crashed": 0}

# Decks where ngspice is the one that is off, and why (docs/DECISIONS.md M13): their verdict stays `wrong` and says so.
SLOPE = "ngspice's AC leaves out the base resistance's own slope; ours is the slope of its DC curve"
TOTAL = "ngspice's total at 3 points a decade; at 1,000 it is ours"
SUMS = "3 points a decade: at 2,000 both programs have one total; at 3 the output's is 4.5% off here and 1.2% there, the input's 0.4% and 29%"
VTL = "ngspice's conductances hold a factor of VTL's limit fixed; ours are the slopes of its current"
SPREAD = "the kept answer is the limit of a very small spread, and ours the spread of a value that strays by 10%: three times sigma 7.711 mV for 7.612, and 100,000 runs of .mc on this deck have 7.70 and 7.73, known to 0.02; the columns are moves of a tenth of a sigma, 3e-5 from the limit (docs/DECISIONS.md NL51)"
STEPS = "the kept answer is ngspice's at its own steps, 86 to 194 mV from its own fine run at the worst; ours is 54 mV from that and from its own, which are 1.8 mV apart (docs/DECISIONS.md T18)"
TXL = ("over the whole wave, not at this first sample alone, the kept answer of ngspice 44 is 0.48 V from ours at v(2) and 0.56 V at v(3); 47 is within 0.06 V of 44. TXL is no line at such a loss, 0.72 neper: "
       "the same line by ngspice 47's own LTRA card is 1.0 mV from ours in steps of 10 ps, its TXL card 0.48 V; and behind 200 ohm of a 1 V source it goes to 1.06 V at 25 ns before it comes to 1 (docs/DECISIONS.md T18)")
ROOM = "HSPICE's rule, temperatures from 25 degrees where the deck has no tnom"
STEPPED = "ESpice's own limit, no rule: ours runs a .tran to each end that the .step gives, at 0.6319 and 0.8646 V of an RC as by hand"
EDGE = "the kept answer is ngspice's at its own steps, further than ours from a careful run of either program"
OURS = {"dc/diode_area_sidewall.sp": "IBV counts per area at level 1 too, by the manual (7.2.2, IBVeff = IBV AREAeff) and ngspice's source since e828574, whose build says 2.684085039 as ours; 47 says 2.666334846, 45 the corpus' 2.356824272 (docs/DECISIONS.md M13)",
        "phasenoise/acphasenoise_rc_ngspice.sp": "the deck's answer has Boltzmann's constant of 2014, 1.38064852e-23, as ngspice; ours is the exact 1.380649e-23 of 2019, whose root is 1.74e-7 more, and so is our noise",
        "regression/bjt_rbb_irb_ac.sp": SLOPE, "regression/bjt_rbb_rbm_ac.sp": SLOPE, "regression/bjt_card_tempco.sp": SLOPE,
        "noise/ngspice_mos1_cs.sp": TOTAL, "noise/ngspice_mos3_cs.sp": TOTAL, "noise/ngspice_vdmos_cs.sp": SUMS, "noise/ngspice_vdmos_theta.sp": SUMS,
        "noise/device_vbic_noise_scale.sp": "ngspice's total at 25 points a decade; at 1,000 it is ours", **{f"noise/device_bsim4_noise{deck}.sp": TOTAL for deck in ("", "_triode", "_tnoimod1", "_ad_body_bias", "_ad_multiplicity3", "_ad_n_forward", "_ad_n_reverse",
                                                                    "_ad_near_zero_forward", "_ad_near_zero_reverse", "_ad_nf4", "_ad_p_forward", "_ad_p_reverse", "_ad_tnoimod0")},
        **{f"noise/device_bsim4_noise_ad_velocity{deck}.sp": f"{VTL}; and {TOTAL}" for deck in ("", "_lc_explicit", "_lc_zero")},
        "noise/contributions.sp": "ngspice's totals at 2 points a decade, 4e-4 from what both programs give at 1,000, where ours are 2e-4 from it, the parts and the whole alike (docs/DECISIONS.md NL44)",
        "hspice/match_diode.sp": SPREAD,
        "hspice/match_diode_is.sp": SPREAD,
        "hspice/match_diode_is_ngspice.sp": SPREAD,
        "hspice/match_diode_ngspice.sp": SPREAD,
        "hspice/meas_match.sp": SPREAD,
        "hspice/meas_match_ngspice.sp": SPREAD,
        "hspice/noise_ac_sweep.sp": "ngspice's totals at 2 points a decade, 2e-4 from ours; every spectrum is within its tolerance, and at 1,000 points both programs give 3.5534e-7 V, from which ours is 1.7e-4 and ngspice's 3.6e-4 (docs/DECISIONS.md NL44)",
        "multi_analysis/device_vbic_ce_amp.sp": "the one column that is missing is a node inside the transistor by ngspice's name for it; the others are within a hundredth of their tolerance",
        "noise/behavioural_resistor_noiseless.sp": "ngspice's rule, that a resistor whose value names a voltage makes no noise; ours has a resistor's (docs/DECISIONS.md NL15)",
        "tran/behavioural_capacitor.sp": "ngspice divides a capacitor by formula by its temperature factor and multiplies a plain one; ours multiplies both (docs/DECISIONS.md NL19)",
        "tran/gear_maxord6_ngspice.sp": "by hand the tank swings with 1 V for ever: ours has 0.3685597 V left at the greatest and ngspice 47 0.3406919, so ours is nearer by 0.028 V; over the whole wave the two are alike, 0.80441 V from the cosine in the mean square for 0.80424. Under uic our first step is shorter (docs/DECISIONS.md SC27, C12); behind a source in place of uic both take the same steps",
        "tran/trap_maxord1_ngspice.sp": "by hand the tank swings with 1 V for ever, and backward Euler damps both programs: ours has 0.0757707 V left, ngspice 47 0.0758471, so at the greatest ours is 7.6e-5 V further off; over the whole wave it is nearer, 0.53267 V from the cosine in the mean square for 0.53301. Under uic our first step is shorter (docs/DECISIONS.md SC27, C12); behind a source in place of uic both take the same steps",
        "tran/trap_xmu_damping.sp": "the kept answer is ngspice 44's, whose last step but one ends at 9.928e-7 s; 47's ends at 9.914e-7 as ours, the times of all 108 points alike and the currents within 2.3e-9 A",
        "tran/bench_tline_ltra1_1_line.sp": STEPS, "tran/bench_tline_ltra2_2_line.sp": STEPS, "tran/bench_tline_txl1_1_line.sp": TXL, "tran/bench_tline_txl2_3_line.sp": TXL,
        "tran/txl_tran_card_length_ignored.sp": "0.5 exp(-0.01/100), by hand: the line has 0.01 ohm, which ngspice's TXL throws away",
        "hspice/behavioural_resistor.sp": "HSPICE's rule, temperatures from 25 degrees where the deck has no tnom; ngspice 47 counts from 27 and says -1.827257196e-03 A on this deck, as ours",
        "hspice/temp_list.sp": f"{ROOM}; ngspice 47 asked for one temperature at a time says the same to 1e-15, and with tnom=25 ours is the kept answer to 1e-15",
        "hspice/tran_segments.sp": "HSPICE's rule, that a second pair on a .tran is its next stretch; in ngspice 47 and here the third number is where the output begins, here 1 ns, and the fourth the longest step, so that no row stands at the first sample, 1 ns",
        "invalid/hspice_unquoted_expression.sp": "HSPICE's rule, no expression without quotes; ours reads one after `key=` (docs/frontend/2-language.md) and says 2 kohm",
        "invalid/netlist_swept_param_on_analysis.sp": STEPPED, "invalid/netlist_swept_param_on_analysis_order.sp": STEPPED,
        "tf/tiny_input_conductance.sp": "1e30 ohm by hand; ngspice says 1e20 for whatever is above it",
        "ac/hicum2_collapsed_resistors.sp": "the kept answer is VACASK's of the maker's 3.2.0, whose silent card has the constants that it keeps for its own 3.1.0; a silent card of level 8 is ngspice's here, and with them its currents at rest are 1e-5 from ngspice 47's for 7e-4 before; `flcomp=310` has the kept answer to ten digits (docs/DECISIONS.md M27)",
        "dc/device_jfet2_temp.sp": "the kept answer is ngspice's at reltol=1e-3, whose Newton ends 8.8e-5 short there; at reltol=1e-9 ngspice 47 is within 2.5e-12 of ours",
        "noise/device_bsim4_noise_rsh_nrd.sp": f"Boltzmann's constant of 2014 in ngspice's load resistor: with the resistor quiet, or warmer by the ratio of the two, the spectra are alike to 4e-15; and {TOTAL}",
        "stress/scaling_inverter_chain_4k.sp": "the kept answer is ngspice's at its own steps, by which the wave passes stage 347 1.2% late in both programs, so that both are 1.8 V off on an edge; the careful runs of the two are 0.04 mV apart",
        "tran/device_hfet_inverter.sp": f"{EDGE}: 0.50 V at the worst, ours 0.45, and the careful runs of the two programs 0.5 mV apart",
        "tran/device_mos6_inverter.sp": f"{EDGE}: 175 mV at the worst, ours 141, and the careful runs of the two programs 0.02 mV apart",
        "invalid/hspice_brace_behavioural.sp": "HSPICE's rule, no braces after vol=; ngspice 47 takes them and says 2 V on this deck, as ours"}


def record(path, names, whole):
    """An earlier run's rows by name. Stops where they are no record of `names`: one that stands twice, and in a `whole` run one missing or too many."""
    rows = [line.rstrip("\n").split("\t") for line in open(path)]
    count = collections.Counter(row[1] for row in rows)
    off = [f"{name} stands {times} times" for name, times in count.items() if times > 1]
    if whole:
        off += [f"{name} is missing" for name in names if name not in count] + [f"{name} is asked no more" for name in count if name not in set(names)]
    if off:
        raise SystemExit(f"{path} is no record of this run: {'; '.join(off[:9])}")
    return {row[1]: row for row in rows}


def main():
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    spice, root = os.path.abspath(sys.argv[1]), os.path.abspath(sys.argv[2])
    told = dict(a.split("=", 1) for a in sys.argv[3:] if "=" in a)
    parts = [a for a in sys.argv[3:] if "=" not in a]
    decks = sorted(os.path.relpath(d, root) for d in glob.glob(os.path.join(root, "**", "*.sp"), recursive=True) if os.path.exists(d[:-3] + ".expected.json"))
    decks = [d for d in decks if not parts or any(p in d for p in parts)]
    known = {deck: (state, why) for deck, (state, _, why) in record(told["known"], decks, not parts).items()} if "known" in told else {}
    with concurrent.futures.ThreadPoolExecutor(8) as pool:
        verdicts = list(pool.map(lambda deck: verdict(spice, os.path.join(root, deck)), decks))
        ngspice = os.path.abspath(told["ngspice"]) if "ngspice" in told else None
        wrong = [k for k, (state, _) in enumerate(verdicts) if state == "wrong"]
        if ngspice:
            for k, same in zip(wrong, pool.map(lambda k: decks[k] not in OURS and as_ngspice(ngspice, os.path.join(root, decks[k]), spice), wrong)):
                if same:
                    verdicts[k] = ("other", verdicts[k][1] + "; ngspice 47 answers this deck as we do")
    if not ngspice:
        for k in wrong:
            was = known.get(decks[k], ("", ""))
            if was[0] == "other" and not moved(was[1], verdicts[k][1]):
                verdicts[k] = was
    lines = [f"{state}\t{deck}\t{why}" + (f"; kept: {OURS[deck]}" if state == "wrong" and deck in OURS else "") for deck, (state, why) in zip(decks, verdicts)]
    if "out" in told:
        open(told["out"], "w").write("\n".join(lines) + "\n")
    worse = []
    better = []
    shifted = []
    for deck, line, (state, why) in zip(decks, lines, verdicts):
        was, before = known.get(deck, (state, why))
        if state != was:
            falls = WORTH[state] < WORTH[was]
            (worse if falls else better).append(f"{'worse' if falls else 'better or as good'}: {was} -> {line}")
        elif state == "wrong" and moved(before, why):
            shifted.append(f"moved: {deck}: {before.split('; ')[0]} -> {why}")
    if known:
        print("\n".join(better + worse + shifted + [f"{len(worse)} worse, {len(shifted)} moved"]))
    elif "out" not in told:
        print("\n".join(lines))
    print(collections.Counter(state for state, _ in verdicts).most_common(), file=sys.stderr)
    return 1 if worse or shifted else 0


if __name__ == "__main__":
    sys.exit(main())
