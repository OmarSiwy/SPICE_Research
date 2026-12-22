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
  with Newton solved `SOLVED` times tighter; Newton's part is what the
  default run differs from that one by, where both take the same steps.
- *Is there a bug?* `ngspice_mode`: the core on ngspice's grid publishing
  ngspice's point must agree with it to `AGREES` volts. That says nothing
  of accuracy.

Usage (after `./build.sh`): python3 accuracy.py <case>...    a record a case into logs/accuracy/
                            python3 accuracy.py table        the records as a table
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
SOLVED = 1e4
AGREES = 1e-9
HALF = 0.6
CLOSED = ("rc", "rlc", "ladder_20")
# What makes the core publish ngspice's point on ngspice's grid: its defaults today, `published=linearised`
# once the core publishes the updated point (docs/DECISIONS.md SC7).
NGSPICE_MODE = ()


class Closed(truth.Curve):
    """A closed form as a waveform: evaluated at every time asked for, never interpolated."""

    def __init__(self, description):
        corners = exact.corners(description)
        times = np.unique(np.concatenate([np.arange(0, description.analysis[2] * (1 + 1e-9), 1e-12), corners]))
        super().__init__(np.column_stack([times, exact.linear(description, times)]), corners)
        self.description = description

    def at(self, times, slope=False):
        return exact.linear(self.description, times, slope)


def defaults(name, description, work, simulator, solved=1.0, pins=()):
    """One run at the default step control, Newton `solved` times tighter: the
    truncation test's product of tolerance and factor stays what it was."""
    import compare
    scaled = {} if solved == 1.0 else dict(reltol=1e-3 / solved, abstol=1e-12 / solved, vntol=1e-6 / solved, trtol=7 * solved, itl4=200)
    tag = f"{name}.{simulator}.{solved:g}.{len(pins)}"
    if simulator == "ngspice":
        out = os.path.join(work, tag)
        run = compare.run_ngspice(compare.NGSPICE, description.ngspice_deck(out, options="".join(f" {k}={v!r}" for k, v in scaled.items())), work, tag)
        return truth.Curve(compare.ngspice_answers(description, run, out), exact.corners(description))
    run = compare.run_core("release", description.core_text(), work, tag, 1, pins=[*pins, *(f"accuracy.{k}={v!r}" for k, v in scaled.items())])
    if run["status"] != "complete":
        raise SystemExit(f"{name}: the core ends {run['status']}")
    return truth.Curve(run["rows"], exact.corners(description))


def same_steps(one, other):
    return len(one.times) == len(other.times) and np.abs(one.times - other.times).max() <= 1e-6 * one.times[-1] / len(one.times)


def late(exactly, curve, error):
    """The largest delay error, in seconds, over the truth's crossings of half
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
        shift = -np.interp(crossing, curve.times, error[:, node]) / slope
        worst = max(worst, np.abs(shift).max(), key=abs)
    return float(worst)


def judged(exactly, curve, nodes):
    error = curve.values - exactly.at(curve.times)
    point, node = np.unravel_index(np.abs(error).argmax(), error.shape)
    return {"worst": float(abs(error[point, node])), "node": nodes[node], "time": float(curve.times[point]),
            "rms": truth.rms(curve.times, error), "delay": late(exactly, curve, error), "points": len(curve.times)}


def answer(name, description, work, say):
    """The truth's curve, its uncertainty in volts and where it comes from."""
    if name in CLOSED:
        return Closed(description), {"uncertainty": 1e-12}, "closed form"
    if name == "one_transistor":
        coarse, fine = (truth.Curve(exact.collocation(description, step, work), exact.corners(description)) for step in (1e-12, 5e-13))
        return fine, {"uncertainty": float(np.abs(coarse.values - fine.at(coarse.times)).max())}, "collocation"
    curve, sure = truth.truth(name, description, work, say=say)
    return curve, sure, "both simulators refined"


def measure(name, say):
    import compare
    record = {"case": name}
    with tempfile.TemporaryDirectory() as work:
        description = compare.CASES[name]()
        compare.watch_swinging(description, work, name)
        nodes = description.watch
        exactly, record["truth"], record["source"] = answer(name, description, work, say)
        runs = {}
        for simulator in ("ngspice", "core"):
            runs[simulator] = defaults(name, description, work, simulator)
            solved = defaults(name, description, work, simulator, SOLVED)
            record[simulator] = judged(exactly, runs[simulator], nodes)
            record[simulator]["steps_part"] = judged(exactly, solved, nodes)["worst"]
            record[simulator]["newton_part"] = float(np.abs(runs[simulator].values - solved.values).max()) if same_steps(runs[simulator], solved) else None
        mode = defaults(name, description, work, "core", pins=NGSPICE_MODE)
        record["ngspice_mode"] = {"same_steps": bool(same_steps(runs["ngspice"], mode))}
        if record["ngspice_mode"]["same_steps"]:
            record["ngspice_mode"]["volts"] = float(np.abs(runs["ngspice"].values - mode.values).max())
        ours, theirs, sure = record["core"]["worst"], record["ngspice"]["worst"], record["truth"]["uncertainty"]
        record["resolved"] = bool(sure <= truth.RESOLVED * theirs)
        record["ratio"] = ours / theirs
        record["closer"] = "unresolved" if not record["resolved"] else "neither" if abs(ours - theirs) <= sure else "core" if ours < theirs else "ngspice"
    return record


def table():
    import compare
    print("| Case | Truth from; sure to, uV | ngspice: worst mV; rms mV; delay ps | Core: worst mV; rms mV; delay ps | Ratio | Closer | Steps' part, mV, ngspice; core | Newton's part, uV, ngspice; core | ngspice mode, V |")
    print("|---|---|---|---|---|---|---|---|---|")
    shown = lambda value, scale: "-" if value is None else f"{value * scale:.3g}"
    for name in compare.CASES:
        path = os.path.join(LOGS, name + ".json")
        if not os.path.exists(path):
            continue
        r = json.load(open(path))
        side = lambda s: f"{s['worst'] * 1e3:.4g} at `{s['node']}`, {s['time'] * 1e12:.0f} ps; {s['rms'] * 1e3:.3g}; {s['delay'] * 1e12:+.3f}"
        mode = r["ngspice_mode"]
        print(f"| `{name}` | {r['source']}; {r['truth']['uncertainty'] * 1e6:.3g} | {side(r['ngspice'])} | {side(r['core'])} | {r['ratio']:.4f} | {r['closer']} | "
              f"{shown(r['ngspice']['steps_part'], 1e3)}; {shown(r['core']['steps_part'], 1e3)} | {shown(r['ngspice']['newton_part'], 1e6)}; {shown(r['core']['newton_part'], 1e6)} | "
              f"{format(mode['volts'], '.1e') if mode['same_steps'] else 'other steps'} |")


def main():
    sys.dont_write_bytecode = True
    import compare
    if sys.argv[1:] == ["table"]:
        table()
        return 0
    if len(sys.argv) < 2 or any(name not in compare.CASES or compare.CASES[name]().analysis[0] != "tran" for name in sys.argv[1:]):
        sys.stderr.write(__doc__)
        return 2
    os.makedirs(LOGS, exist_ok=True)
    for name in sys.argv[1:]:
        record = measure(name, lambda text: print(text, flush=True))
        with open(os.path.join(LOGS, name + ".json"), "w") as handle:
            json.dump(record, handle, indent=1)
        print(json.dumps(record), flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
