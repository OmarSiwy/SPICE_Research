#!/usr/bin/env python3
"""How far ngspice and the core each are from the truth, case by case.

Three questions, kept apart:

- *Who is closer?* Each simulator at its defaults against the truth: the
  closed form or the collocation where the case has one (`exact.py`), else
  both simulators refined (`truth.py`). Worst error with its node and time,
  root mean square over time, and the largest delay error of an edge through
  half the supply. The ratio is the core's worst over ngspice's. Nobody is
  called closer unless the two differ by more than the truth's uncertainty.
- *What costs it?* The steps' part is the error of the same step control
  with Newton solved up to `SOLVED[0]` times tighter, as far as rounding lets
  the run finish; Newton's part is what the default run differs from that
  one by, where both take the same steps.
- *Is there a bug?* `ngspice_mode`: the core on ngspice's grid publishing
  ngspice's point must agree with it to `AGREES` volts, from its own
  operating point's start and from ngspice's (the continuation ladder). Where
  a steep step leaves more, both with Newton solved decide: equations that
  differ stay apart, two last iterates of one equation come together. None
  of it says anything of accuracy.

Usage (after `./build.sh`): python3 accuracy.py <case>...    a record a case into logs/accuracy/
                            python3 accuracy.py table        the records as a table
`ACCURACY_CACHE=<folder>` keeps the truths there: they do not change with the core's loop.
"""
import json
import os
import sys
import tempfile

import numpy as np

import exact
import truth

HERE = os.path.dirname(os.path.abspath(__file__))
LOGS = os.path.join(HERE, "logs", "accuracy")
SOLVED = (1e4, 1e3, 1e2)
STATIC = 1e6  # the same for the cases without a time step
# From 1e3 on ngspice settles on the shuffled mesh by no ladder, and is up to 1.5e-6 V off; at 1e2 it is within 2.2e-13 of the core at 1e6.
STATIC_NGSPICE = {"op_mesh_1k_shuffled": 1e2}
AGREES = 1e-9
AGREES_SOLVED = 1e-8  # with Newton solved in both: rounding of two differently ordered eliminations
HALF = 0.6
EDGE = 1e9  # volts a second, 1 mV a picosecond: a slower crossing of half the supply is a drift, not an edge
PATIENCE = 300  # seconds a solved run may take before a looser one is tried
CLOSED = ("rc", "rlc", "ladder_20")
# What makes the core publish ngspice's point on ngspice's grid (docs/DECISIONS.md SC7).
NGSPICE_MODE = ("published=linearised",)
# The other choice: the point after Newton's last update.
UPDATED = ("published=updated",)


class Closed(truth.Curve):
    """A closed form as a waveform: evaluated at every time asked for, never interpolated."""

    def __init__(self, description):
        corners = exact.corners(description)
        times = np.unique(np.concatenate([np.arange(0, description.analysis[2] * (1 + 1e-9), 1e-12), corners]))
        super().__init__(np.column_stack([times, exact.linear(description, times)]), corners)
        self.description = description

    def at(self, times, slope=False):
        return exact.linear(self.description, times, slope)


def solved_run(name, description, work, simulator):
    """The default step control with Newton as tight as the run survives, and how tight that was."""
    for times in SOLVED:
        curve = defaults(name, description, work, simulator, times)
        if curve is not None:
            return curve, times
    return None, None


def defaults(name, description, work, simulator, solved=1.0, pins=()):
    """One run at the default step control, Newton `solved` times tighter: the
    truncation test's product of tolerance and factor stays what it was. None
    when it does not reach the end; ngspice says so nowhere but in its last point.
    The operating point's limits rise with it: at ngspice's own every one of its
    ladders fails on `mesh_600` at 1e4, and it starts 0.3 mV off."""
    import compare
    scaled = {} if solved == 1.0 else dict(reltol=1e-3 / solved, abstol=1e-12 / solved, vntol=1e-6 / solved, trtol=7 * solved, itl1=1000, itl2=1000, itl4=200)
    tag = f"{name}.{simulator}.{solved:g}.{len(pins)}"
    if simulator == "ngspice":
        out = os.path.join(work, tag)
        run = compare.run_ngspice(compare.NGSPICE, description.ngspice_deck(out, options="".join(f" {k}={v!r}" for k, v in scaled.items())), work, tag)
        rows = compare.ngspice_answers(description, run, out)
        return truth.Curve(rows, exact.corners(description)) if rows[-1][0] >= description.analysis[2] * (1 - 1e-9) else None
    run = compare.run_core("release", description.core_text(), work, tag, 1, seconds=None if solved == 1.0 else PATIENCE, pins=[*pins, *(f"accuracy.{k}={v!r}" for k, v in scaled.items())])
    if run["status"] != "complete":
        return None
    return truth.Curve(run["rows"], exact.corners(description))


def same_steps(one, other):
    return len(one.times) == len(other.times) and np.abs(one.times - other.times).max() <= 1e-6 * one.times[-1] / len(one.times)


def late(exactly, curve, error):
    """The largest delay error, in seconds, over the truth's edges through half
    the supply: minus the run's error there over the truth's slope. The error is
    interpolated, not the waveform, which moves too fast between two steps."""
    worst = 0.0
    for node in range(exactly.values.shape[1]):
        above = exactly.values[:, node] > HALF
        at = np.flatnonzero(above[1:] != above[:-1])
        if len(at) == 0:
            continue
        times, values = exactly.times, exactly.values[:, node]
        crossing = times[at] + (HALF - values[at]) * (times[at + 1] - times[at]) / (values[at + 1] - values[at])
        slope = exactly.at(crossing, slope=True)[:, node]
        crossing, slope = crossing[np.abs(slope) >= EDGE], slope[np.abs(slope) >= EDGE]
        if len(crossing) == 0:
            continue
        shift = -np.interp(crossing, curve.times, error[:, node]) / slope
        worst = max(worst, np.abs(shift).max(), key=abs)
    return float(worst)


def apart(theirs, ours, nodes):
    """Two runs on the same steps: the most they differ, and where they first differ by more than `AGREES`."""
    gap = np.abs(theirs.values - ours.values)
    over = np.argwhere(gap > AGREES)
    first = None if len(over) == 0 else {"node": nodes[over[0][1]], "time": float(theirs.times[over[0][0]]), "volts": float(gap[tuple(over[0])])}
    return {"volts": float(gap.max()), "start": float(gap[0].max()), "first": first}


def judged(exactly, curve, nodes):
    error = curve.values - exactly.at(curve.times)
    point, node = np.unravel_index(np.abs(error).argmax(), error.shape)
    return {"worst": float(abs(error[point, node])), "node": nodes[node], "time": float(curve.times[point]),
            "rms": truth.rms(curve.times, error), "delay": late(exactly, curve, error), "points": len(curve.times)}


def ngspice_mode(name, description, work, ngspice, nodes, tight):
    """The bug detector: the core publishing ngspice's point on its grid. It
    agrees within `AGREES`, or, where Newton's last iterates part, within
    `AGREES_SOLVED` once both are solved `tight` times further."""
    found = {}
    for start, pins in (("own_start", NGSPICE_MODE), ("ngspice_start", (*NGSPICE_MODE, "initialiser=continuation"))):
        mode = defaults(name, description, work, "core", pins=pins)
        found[start] = apart(ngspice, mode, nodes) if mode is not None and same_steps(ngspice, mode) else None
    pair = [defaults(name, description, work, simulator, tight) for simulator in ("ngspice", "core")] if tight else [None]
    found["both_solved"] = apart(*pair, nodes) if None not in pair and same_steps(*pair) else None
    within = lambda key, volts: found[key] is not None and found[key]["volts"] <= volts
    return found | {"agree": found["own_start"] is not None and (within("own_start", AGREES) or within("both_solved", AGREES_SOLVED))}


def careful(name, description, work, exactly, nodes):
    """What a user buys with the two usual tighter settings, on the core at
    ngspice's point: `reltol` a tenth, and the longest step a quarter."""
    import compare
    _, print_step, end = description.analysis
    settings = {"default": (0, ()), "reltol_1e-4": (0, ("accuracy.reltol=1e-4",)), "quarter_step": (min(print_step, end / 50) / 4, ())}
    found = {}
    for label, (step_max, pins) in settings.items():
        run = compare.run_core("release", description.core_text(step_max=step_max), work, f"{name}.careful.{label}", 1, pins=[*NGSPICE_MODE, *pins])
        curve = truth.Curve(run["rows"], exact.corners(description))
        found[label] = judged(exactly, curve, nodes) | {"iterations": run["steps"]["iterations"]}
    return found


def answer(name, description, work, say):
    """The truth's curve, its uncertainty in volts and where it comes from."""
    if name in CLOSED:
        return Closed(description), {"uncertainty": 1e-12}, "closed form"
    kept = os.path.join(os.environ["ACCURACY_CACHE"], name + ".npz") if "ACCURACY_CACHE" in os.environ else None
    if kept and os.path.exists(kept):
        held = np.load(kept, allow_pickle=True)
        return truth.Curve(held["rows"], held["corners"]), json.loads(str(held["sure"])), str(held["source"])
    if name == "one_transistor":
        coarse, fine = (truth.Curve(exact.collocation(description, step, work), exact.corners(description)) for step in (1e-12, 5e-13))
        curve, sure, source = fine, {"uncertainty": float(np.abs(coarse.values - fine.at(coarse.times)).max())}, "collocation"
    else:
        (curve, sure), source = truth.truth(name, description, work, say=say), "both simulators refined"
    if kept:
        np.savez(kept, rows=np.column_stack([curve.times, curve.values]), corners=curve.corners, sure=json.dumps(sure), source=source)
    return curve, sure, source


def measure(name, say):
    import compare
    record = {"case": name}
    with tempfile.TemporaryDirectory() as work:
        description = compare.CASES[name]()
        compare.watch_swinging(description, work, name)
        nodes = description.watch
        exactly, record["truth"], record["source"] = answer(name, description, work, say)
        runs, tight = {}, {}
        for simulator in ("ngspice", "core"):
            runs[simulator] = defaults(name, description, work, simulator)
            if runs[simulator] is None:
                raise SystemExit(f"{name}: {simulator} does not finish at its defaults")
            solved, times = solved_run(name, description, work, simulator)
            tight[simulator] = times
            record[simulator] = judged(exactly, runs[simulator], nodes) | {"solved_times_tighter": times, "steps_part": None, "newton_part": None}
            if solved is not None:
                record[simulator]["steps_part"] = judged(exactly, solved, nodes)["worst"]
                if same_steps(runs[simulator], solved):
                    record[simulator]["newton_part"] = float(np.abs(runs[simulator].values - solved.values).max())
        common = min(tight.values()) if None not in tight.values() else None
        record["ngspice_mode"] = ngspice_mode(name, description, work, runs["ngspice"], nodes, common)
        record["careful"] = careful(name, description, work, exactly, nodes)
        updated = defaults(name, description, work, "core", pins=UPDATED)
        record["core_updated"] = judged(exactly, updated, nodes) if updated is not None else None
        if updated is not None and solved is not None and same_steps(updated, solved):
            record["core_updated"]["newton_part"] = float(np.abs(updated.values - solved.values).max())
        ours, theirs, sure = record["core"]["worst"], record["ngspice"]["worst"], record["truth"]["uncertainty"]
        record["resolved"] = bool(sure <= truth.RESOLVED * theirs)
        record["ratio"] = ours / theirs
        record["closer"] = "unresolved" if not record["resolved"] else "neither" if abs(ours - theirs) <= sure else "core" if ours < theirs else "ngspice"
    return record


def static_values(description, name, work, simulator, tight):
    """An operating point's, a sweep's or an AC response's values, one row a
    point. An AC value is divided by its magnitude later, so it stays complex.
    `tight` is how many times tighter than the defaults Newton is solved."""
    import compare
    kind = description.analysis[0]
    options = {} if tight == 1 else dict(reltol=1e-3 / tight, vntol=1e-6 / tight, abstol=max(1e-12 / tight, 1e-15), itl1=1000, itl2=1000)
    tag = f"{name}.{simulator}.{tight}"
    if simulator == "ngspice":
        out = os.path.join(work, tag)
        run = compare.run_ngspice(compare.NGSPICE, description.ngspice_deck(out, options="".join(f" {k}={v!r}" for k, v in options.items())), work, tag)
        found = compare.ngspice_answers(description, run, out)
        if kind == "op":
            return np.array([[found[f"v({node})"] for node in description.nodes]])
        rows = np.array(found)[:, 1:]
        return rows[:, 0::2] + 1j * rows[:, 1::2] if kind == "ac" else rows
    run = compare.run_core("release", description.core_text(), work, tag, 1, pins=[f"accuracy.{k}={v!r}" for k, v in options.items()])
    if run["status"] != "complete":
        raise SystemExit(f"{name}: the core ends {run['status']}")
    if kind == "op":
        place = {column: k for k, column in enumerate(run["columns"])}
        return np.array([[run["rows"][0][place[f"v({node})"]] for node in description.nodes]])
    rows = np.array(run["rows"])
    return rows[:, 2::2] + 1j * rows[:, 3::2] if kind == "ac" else rows[:, 1:]


def measure_static(name):
    """The cases without a time step: the truth is both simulators solved to
    rounding. An AC response's errors are shares of its magnitude, the others volts."""
    import compare
    description = compare.CASES[name]()
    with tempfile.TemporaryDirectory() as work:
        solved = {who: static_values(description, name, work, who, STATIC_NGSPICE.get(name, STATIC) if who == "ngspice" else STATIC) for who in ("ngspice", "core")}
        exactly = (solved["ngspice"] + solved["core"]) / 2
        scale = np.abs(exactly) if description.analysis[0] == "ac" else 1.0
        worst = lambda a, b: float((np.abs(a - b) / scale).max())
        record = {"case": name, "kind": description.analysis[0], "uncertainty": worst(solved["ngspice"], solved["core"])}
        for who in ("ngspice", "core"):
            shares = np.abs(static_values(description, name, work, who, 1) - exactly) / scale
            record |= {who: float(shares.max()), who + "_rms": float(np.sqrt((shares ** 2).mean()))}
    return record


def static_table(records):
    print("\n| Case | Truth sure to | ngspice, worst; rms | Core, worst; rms |\n|---|---|---|---|")
    for r in records:
        unit = "of the magnitude" if r["kind"] == "ac" else "V"
        print(f"| `{r['case']}` | {r['uncertainty']:.1e} {unit} | {r['ngspice']:.1e}; {r['ngspice_rms']:.1e} | {r['core']:.1e}; {r['core_rms']:.1e} |")


def other_method():
    """Per case of the steps batch's record, `c-ros3p`'s worst error and its factors, each as a share of ngspice's."""
    path = os.path.join(HERE, "..", "campaign", "steps", "logs", "beside_1k.txt")
    found, case, theirs = {}, None, None
    for line in open(path) if os.path.exists(path) else ():
        if not line.startswith(" "):
            case = line.split(":")[0]
        fields = line.replace("|", " ").split()
        if fields[:1] in (["ngspice"], ["c-ros3p"]) and "factors" in fields:
            row = float(fields[-3]), int(fields[fields.index("factors") - 1])
            if fields[0] == "ngspice":
                theirs = row
            else:
                found[case] = row[0] / theirs[0], row[1] / theirs[1]
    return found


def table():
    import compare
    names = [name for name in compare.CASES if os.path.exists(os.path.join(LOGS, name + ".json"))]
    records = [json.load(open(os.path.join(LOGS, name + ".json"))) for name in names]
    steps = [r for r in records if "kind" not in r]
    shown = lambda value, scale: "-" if value is None else f"{value * scale:.3g}"
    side = lambda s: f"{s['worst'] * 1e3:.4g}; {s['rms'] * 1e3:.3g}; {s['delay'] * 1e12:+.2f}"
    print("Worst error in mV; its root mean square over time in mV; the largest delay error of an edge in ps.\n")
    print("| Case | Truth sure to, uV | Worst at | ngspice | Core, ngspice's point | Core, updated point | Closer |\n|---|---|---|---|---|---|---|")
    for r in steps:
        worst = r["ngspice"]
        print(f"| `{r['case']}` | {r['truth']['uncertainty'] * 1e6:.2g} ({r['source']}) | `{worst['node']}`, {worst['time'] * 1e12:.0f} ps | {side(worst)} | {side(r['core'])} | {side(r['core_updated'])} | {r['closer']} |")
    print("\nWhere the error comes from, and the bug detector.\n")
    print("| Case | Steps' part, mV, ngspice; core | Newton's part, uV, ngspice; core; updated point | ngspice mode, V: own start; ngspice's; both solved | |\n|---|---|---|---|---|")
    for r in steps:
        n, c, mode = r["ngspice"], r["core"], r["ngspice_mode"]
        gaps = "; ".join("other steps" if mode[key] is None else format(mode[key]["volts"], ".1e") for key in ("own_start", "ngspice_start", "both_solved"))
        print(f"| `{r['case']}` | {shown(n['steps_part'], 1e3)}; {shown(c['steps_part'], 1e3)} | {shown(n['newton_part'], 1e6)}; {shown(c['newton_part'], 1e6)}; {shown(r['core_updated'].get('newton_part'), 1e6)} | {gaps} | {'agrees' if mode['agree'] else '**differs**'} |")
    print("\nWhat a smaller error costs: worst in mV; rms in mV; points; Newton iterations against the default. "
          "`c-ros3p` is another method (research/campaign/steps), counted on every node and not on the watched ones: "
          "its worst error as a share of ngspice's there, and its factors against ngspice's.\n")
    print("| Case | Default | `reltol` 1e-4 | A quarter of the longest step | Cheapest to a tenth of the worst error | `c-ros3p` |\n|---|---|---|---|---|---|")
    ros3p = other_method()
    for r in steps:
        base = r["careful"]["default"]["iterations"]
        cells = [f"{v['worst'] * 1e3:.4g}; {v['rms'] * 1e3:.3g}; {v['points']}; x{v['iterations'] / base:.2f}" for v in r["careful"].values()]
        enough = [(v["iterations"] / base, label) for label, v in r["careful"].items() if v["worst"] <= r["careful"]["default"]["worst"] / 10]
        cheapest = "{1}, x{0:.2f}".format(*min(enough)) if enough else "neither"
        share = "x{:.2f}; factors x{:.2f}".format(*ros3p[r["case"]]) if r["case"] in ros3p else "-"
        print(f"| `{r['case']}` | " + " | ".join(cells) + f" | {cheapest} | {share} |")
    static_table([r for r in records if "kind" in r])


def main():
    sys.dont_write_bytecode = True
    import compare
    if sys.argv[1:] == ["table"]:
        table()
        return 0
    if len(sys.argv) < 2 or any(name not in compare.CASES for name in sys.argv[1:]):
        sys.stderr.write(__doc__)
        return 2
    os.makedirs(LOGS, exist_ok=True)
    for name in sys.argv[1:]:
        steps = compare.CASES[name]().analysis[0] == "tran"
        record = measure(name, lambda text: print(text, flush=True)) if steps else measure_static(name)
        with open(os.path.join(LOGS, name + ".json"), "w") as handle:
            json.dump(record, handle, indent=1)
        print(json.dumps(record), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
