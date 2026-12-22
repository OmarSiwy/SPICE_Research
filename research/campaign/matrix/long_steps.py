#!/usr/bin/env python3
"""Long steps on a real circuit: held factors against a reference made twice.

    python3 long_steps.py <case>[@f|^f],... "<ideas> [name=value ...]" ...      one line of JSON a run

`case@f`: every time of the deck times f, edges too. `case^f`: the edges as they are, everything between them and the longest
step times f: a burst, then a long quiet. The reference is the exact solver with ce-publish at a tenth of the tolerances and a
quarter of the longest step, then halved until halving moves it by under 0.5% of ngspice's own error, worst and rms (`resolution`:
what it last moved by, as a share of that error). A run is read along its lines at every time of the finest reference.
"""
import json
import os
import sys

import judge
import numpy as np

DATA = judge.DATA
REFERENCE = os.environ.get("REFERENCE", "fronts,ce-publish").split()          # what solves the reference: exact, or a held factor to 1e-12 V
LEAST = float(os.environ.get("LEAST_STEP", "0.01"))      # the reference is halved until its longest step is under this share


def deck(name):
    if "^" not in name:
        return judge.ready(name)
    base, _, factor = name.partition("^")
    judge.ready(base)
    folder = os.path.join(DATA, "cases")
    with open(os.path.join(folder, name + ".txt"), "w") as out:
        for line in open(os.path.join(folder, base + ".txt")):
            w = line.split()
            if w and w[0] == "vpulse":
                delay, rise, fall, width, period = map(float, w[5:10])
                f = float(factor)
                w[5:10] = [repr(v) for v in (delay * f, rise, fall, period * f / 2 - rise, period * f)]
                line = " ".join(w) + "\n"
            elif w and w[0] == "tran":
                line = f"tran {float(w[1]) * float(factor)!r} {float(w[2]) * float(factor)!r}\n"
            out.write(line)
    with open(os.path.join(folder, base + ".ngspice"), "rb") as file:
        _, columns = np.fromfile(file, np.int64, 2)
        start = np.fromfile(file, np.float64, columns + 1)
    judge.cases.write_table(os.path.join(folder, name + ".ngspice"), start[None, :])
    return name


def apart(run, reference):
    """Worst node and time, and the rms over nodes and time, of `run` read at the reference's times."""
    a, b = judge.waveform(run), judge.waveform(reference)
    ta, tb = np.array(a[:, 0]), np.array(b[:, 0])
    at = np.clip(np.searchsorted(ta, tb), 1, len(ta) - 1)
    step = np.diff(tb, prepend=0.0)
    worst, square = 0.0, 0.0
    for k in range(0, len(tb), 64):
        j = at[k:k + 64]
        u = ((tb[k:k + 64] - ta[j - 1]) / (ta[j] - ta[j - 1]))[:, None]
        e = np.array(a[j - 1, 1:]) * (1 - u) + np.array(a[j, 1:]) * u - np.array(b[k:k + 64, 1:])
        worst = max(worst, float(np.abs(e).max()))
        square += float(((e ** 2).mean(1) * step[k:k + 64]).sum())
    return [worst, (square / step.sum()) ** 0.5]


def added(run, exact):
    """The distance on the same grid, or None where the grids differ."""
    a, b = judge.waveform(run), judge.waveform(exact)
    if a.shape != b.shape or np.abs(a[:, 0] - b[:, 0]).max() > 1e-20:
        return None
    worst, square = 0.0, 0.0
    for k in range(0, len(a), 64):
        e = np.array(a[k:k + 64, 1:]) - np.array(b[k:k + 64, 1:])
        worst, square = max(worst, float(np.abs(e).max())), square + float((e ** 2).sum())
    return [worst, (square / a[:, 1:].size) ** 0.5]


def main():
    judge.subprocess.run(["make", "-s", "-C", judge.TESTBED, f"BUILD={os.path.dirname(judge.BINARY)}"], check=True)
    if not os.path.exists(os.path.join(DATA, "model")):
        os.symlink("/home/claude/work/testbed-data/model", os.path.join(DATA, "model"))
    for name in sys.argv[1].split(","):
        case = deck(name)
        wave = {k: os.path.join(DATA, f"long.{os.getpid()}.{k}") for k in ("ngspice", "exact", "fine", "finer", "idea")}
        stock = judge.simulate(case, "fronts", [], wave["ngspice"])
        exact = judge.simulate(case, "fronts,ce-publish", [], wave["exact"])
        quarter = 0.25
        fine = judge.simulate(case, REFERENCE[0], [*REFERENCE[1:], "scale=0.1", "most_rounds=2000000", f"longest_step_scale={quarter}"], wave["fine"])
        while True:
            quarter /= 2
            finer = judge.simulate(case, REFERENCE[0], [*REFERENCE[1:], "scale=0.1", "most_rounds=2000000", f"longest_step_scale={quarter}"], wave["finer"])
            refused = [d["refused"] for d in (stock, exact, fine, finer) if "refused" in d]
            if refused:
                print(json.dumps({"case": case, "refused": refused}), flush=True)
                break
            own, moved = apart(wave["ngspice"], wave["finer"]), apart(wave["fine"], wave["finer"])
            resolution = max(moved[0] / own[0], moved[1] / own[1])
            if resolution < 0.005 or quarter < LEAST:
                break
            os.replace(wave["finer"], wave["fine"])
        if refused:
            continue
        c = exact["counts"]
        print(json.dumps({"case": case, "idea": "exact", "steps": c["steps"], "rejected": c["rejected"], "iterations": c["iterations"], "ngspice_iterations": stock["counts"]["iterations"], "error": apart(wave["exact"], wave["finer"]),
                          "ngspice_error": own, "ngspice_added": added(wave["ngspice"], wave["exact"]), "reference_steps": finer["counts"]["steps"], "resolution": resolution}), flush=True)
        for line in sys.argv[2:]:
            idea, *settings = line.split()
            d = judge.simulate(case, idea, settings, wave["idea"])
            if "refused" in d:
                print(json.dumps({"case": case, "idea": line, "refused": d["refused"]}), flush=True)
                continue
            c, n = d["counts"], d["notes"]
            print(json.dumps({"case": case, "idea": line, "steps": c["steps"], "rejected": c["rejected"], "iterations": c["iterations"], "factors": c["factors"], "sweeps": c["solves"], "worst_solve": n.get("most_directions"), "fallbacks": n.get("fallbacks", 0),
                              **{k: n[k] for k in ("whole_factors", "whole_solves", "whole_sweeps", "whole_entries", "whole_refused", "left") if k in n}, "solve_entries": c["solve_entries"], "added": added(wave["idea"], wave["exact"]), "error": apart(wave["idea"], wave["finer"])}), flush=True)
        for path in wave.values():
            if os.path.exists(path):
                os.remove(path)


if __name__ == "__main__":
    os.makedirs(os.path.join(DATA, "cases"), exist_ok=True)
    main()
