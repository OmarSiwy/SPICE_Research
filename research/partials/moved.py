#!/usr/bin/env python3
"""The circuits of steps.py at moved tolerances: what one run says of an error is partly where its points happened to fall.
Usage: python3 -I research/partials/moved.py <vs-driver with the marks> <vs-driver without> <ngspice> <scratch folder>
Per circuit 40 runs each way, all four tolerances times 0.8 to 1.25 together; the middle run's iterations, rms error and lateness, the pairs'
ratios, and then the error at a half and a quarter of the print step, for whether what is left is the step's."""
import math
import os
import statistics
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
exec(compile(open(HERE + "/steps.py").read().replace("\nmain()\n", "\n"), "steps.py", "exec"))
SCALES = [0.8 * (1.25 / 0.8) ** (k / 39) for k in range(40)]
TOLERANCES = {"reltol": 1e-3, "vntol": 1e-6, "abstol": 1e-12, "chgtol": 1e-14}


def lateness(rows, careful, shape, until):
    """A ring's period against the careful run's, in percent; a chain's mean edge, in ps."""
    _, times = timing(rows, shape, until)
    _, wanted = timing(careful, shape, until)
    return (times[0] / wanted[0] - 1) * 100 if shape == "ring" else statistics.mean(abs(a - b) for a, b in zip(times, wanted)) * 1e12


def ngspice(program, deck, scale, scratch):
    data = scratch + "/moved.data"
    moved = " ".join(f"{name}={value * scale:g}" for name, value in TOLERANCES.items())
    open(scratch + "/moved.cir", "w").write(deck.replace("DATA", data).replace(".options klu", ".options klu " + moved))
    said = subprocess.run([program, "-b", scratch + "/moved.cir"], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60).stdout
    rows = [list(map(float, line.split())) for line in open(data)]
    os.unlink(data)
    return int(re.search(r"iterations = (\d+)", said)[1]), rows


def compare():
    marked, whole, program, scratch = sys.argv[1:]
    for model, shape, count in CIRCUITS:
        text, until = ours(model, shape, count), end(shape)
        careful = run(marked, text, FINE, scratch)[4]
        deck = theirs(model, shape, count, "DATA")
        seen = {"marks": [], "whole": [], "ngspice": []}
        for scale in SCALES:
            moved = [f"accuracy.{name}={value * scale:g}" for name, value in TOLERANCES.items()]
            for name, driver in (("marks", marked), ("whole", whole)):
                status, _, _, iterations, rows = run(driver, text, moved, scratch)
                assert status == "complete"
                seen[name].append((iterations, rms(rows, careful, until), lateness(rows, careful, shape, until)))
            iterations, rows = ngspice(program, deck, scale, scratch)
            seen["ngspice"].append((iterations, rms(rows, careful, until), lateness(rows, careful, shape, until)))
        unit = "%" if shape == "ring" else "ps"
        for name, runs in seen.items():
            each = [[run_[k] for run_ in runs] for k in range(3)]
            print(f"{model}\t{shape}\t{name}\titerations {statistics.median(each[0]):.0f}\trms {statistics.median(each[1]):.5f} ({min(each[1]):.5f} to {max(each[1]):.5f})\tlate {statistics.median(each[2]):+.2f} {unit} ({min(each[2]):+.2f} to {max(each[2]):+.2f})", flush=True)
        pairs = lambda a, b, k: statistics.median(x[k] / y[k] for x, y in zip(seen[a], seen[b]))
        print(f"= {model} {shape}: complete against the marks {pairs('whole', 'marks', 0):.3f} of the iterations, {pairs('whole', 'marks', 1):.3f} of the error; against ngspice {pairs('whole', 'ngspice', 1):.3f} of the error", flush=True)
        steps = []
        for part in (1, 2, 4):
            finer = text.replace("tran 1e-11 ", f"tran {1e-11 / part:g} ")
            steps.append(" and ".join(f"{rms(run(driver, finer, [], scratch)[4], careful, until):.5f}" for driver in (marked, whole)))
        print(f"  the error with the marks and complete at the print step, a half and a quarter of it: {'; '.join(steps)}", flush=True)


compare()
