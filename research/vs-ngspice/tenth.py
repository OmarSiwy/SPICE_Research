#!/usr/bin/env python3
"""Accuracy of the decks in use, which have no fine table: judged over the
first part of their run, where refined runs are affordable.

Usage (from this directory; `runner.sh tenth` prepares a runner of GitHub's):
    python3 -I tenth.py [part=10] <layout>...

*What is judged* is what a user gets: the whole run of each program at its
defaults (ngspice 45.2 with KLU, the core as it runs, the core without replay), cut
at the stop time over `part`. Shortening the run itself would shorten the
longest step both allow, a fiftieth of the run, and judge another run.
*The truth* is ngspice over that part alone at steps of at most 1/2 ps, with
reltol 1e-6, vntol 1e-9 and abstol 1e-13. What it leaves open is measured in
two ways: a third of its distance from the same at 1 ps (the trapezoid's error
falls four times), and the distance of the core refined alike, whose device
code, solver and step control are its own.
*The error* is at a program's own points, over the watched nodes of
fastest.py: the worst with its node and moment, and the root mean square.
Counts and voltages only, no times.
"""
import os
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)  # `-I` leaves the script's own folder out
sys.dont_write_bytecode = True
import compare  # noqa: E402
import fastest  # noqa: E402

TIGHT = {"reltol": 1e-6, "vntol": 1e-9, "abstol": 1e-13}
CAP = 0.5e-12


def refined_ngspice(circuit, step, stop, cap, place, work):
    path, out = os.path.join(work, "fine.cir"), os.path.join(work, "fine.out")
    lines = circuit.elements + [".options acct klu " + " ".join(f"{k}={v!r}" for k, v in TIGHT.items()), ".control", "set wr_singlescale", "set wr_vecnames", "option numdgt=17"]
    lines += [f"tran {step!r} {stop!r} 0 {cap!r} uic", f"wrdata {out} " + " ".join(f"v({n})" for n in circuit.watch), "quit", ".endc", ".end"]
    open(path, "w").write("\n".join(lines) + "\n")
    fastest.held_to(place, [os.path.join(fastest.ORACLE, "ng", "bin", "ngspice"), "-b", path], work)
    return reached(np.loadtxt(out, skiprows=1, ndmin=2), stop)


def refined_core(circuit, step, stop, cap, place, work):
    """`circuit` again under another name and with its transient line capped, tolerances as ngspice's."""
    lines = circuit.core.splitlines()
    at = next(k for k, line in enumerate(lines) if line.startswith("tran "))
    lines[at] = f"tran {step!r} {stop!r} {cap!r}"
    path, answers = os.path.join(work, "fine.txt"), os.path.join(work, "fine.answers")
    open(path, "w").write("\n".join(lines) + "\n")
    fastest.held_to(place, [compare.DRIVER["release"], path, answers, "workers=1", "repeats=1"] + [f"accuracy.{k}={v!r}" for k, v in TIGHT.items()], work)
    out = compare.parse_core(open(answers).read())
    if out["status"] != "complete":
        raise SystemExit(f"the refined core: {out['status']}")
    return reached(np.asarray(out["rows"]), stop)


def reached(rows, stop):
    if rows[-1, 0] < 0.9999 * stop:
        raise SystemExit(f"a refined run stopped at {rows[-1, 0]:.4g} s of {stop:.4g}")
    return rows


def away(rows, truth):
    return np.column_stack([rows[:, k] - np.interp(rows[:, 0], truth[:, 0], truth[:, k]) for k in range(1, rows.shape[1])])


def shown(circuit, rows, truth):
    error = away(rows, truth)
    row, column = divmod(int(np.abs(error).argmax()), error.shape[1])
    return f"worst {error[row, column] * 1e3:+.4g} mV (`{circuit.watch[column]}` at {rows[row, 0] * 1e9:.4g} ns), rms {np.sqrt((error ** 2).mean()) * 1e3:.4g} mV"


def main():
    names = [a for a in sys.argv[1:] if "=" not in a]
    part = float(dict(a.split("=", 1) for a in sys.argv[1:] if "=" in a).get("part", 10))
    if not names:
        sys.stderr.write(__doc__)
        return 2
    place = fastest.real_cores()[:1]
    for name in names:
        circuit = fastest.Layout(name)
        step, stop = (float(w) for w in circuit.tran.split()[1:3])
        end = stop / part
        with tempfile.TemporaryDirectory() as work:
            _, answers = fastest.seconds_of_ngspice(circuit, (None, None, "ng", "KLU", 0, 1), place, work)
            runs = {"ngspice": np.asarray(answers["rows"])}
            for variant, (pins, target) in fastest.CORES.items():
                if target:
                    continue  # another compiler target, the same answers to the last bit or nearly
                runs[f"core, {variant}"] = np.asarray(fastest.run_core(circuit, place, work, "release", pins)["rows"])
            coarse, truth = (refined_ngspice(circuit, step, end, cap, place, work) for cap in (2 * CAP, CAP))
            own = refined_core(circuit, step, end, CAP, place, work)
        print(f"\n`{name}`: the first {end * 1e9:.4g} of {stop * 1e9:.4g} ns, {len(circuit.watch)} of {len(circuit.nodes)} nodes; the truth has {len(truth)} points", flush=True)
        print(f"- open in the truth: a third of its distance from 1 ps: {np.abs(away(coarse, truth)).max() / 3 * 1e3:.3g} mV at worst; the core refined alike: {shown(circuit, own, truth)}")
        swing = truth[:, 1:].max(0) - truth[:, 1:].min(0)
        print(f"- watched nodes that move over 0.1 V in this part: {int((swing > 0.1).sum())}")
        base = None
        for label, rows in runs.items():
            cut = rows[rows[:, 0] <= end]
            error = away(cut, truth)
            size = np.array([np.abs(error).max(), np.sqrt((error ** 2).mean())])
            base = size if base is None else base
            print(f"- {label}: {len(cut)} points, {shown(circuit, cut, truth)}; over ngspice's: {size[0] / base[0]:.3f}, {size[1] / base[1]:.3f}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
