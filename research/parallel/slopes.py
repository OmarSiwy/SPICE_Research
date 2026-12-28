"""What a point of a search costs with all its slopes, in runs of its circuit: the decks of `problems.py`, and `run-slopes` over them.

python3 slopes.py <run-slopes>     (zig build run-slopes -Doptimize=ReleaseFast --prefix <folder>)

The line, of the verdict `run-beside`: assumed 1.5 runs, dropped at 2.2 or more. Each problem at three points drawn about its
guess (at the guess itself two transistors of the cascode have one size, and so one batch, which a slope would cut in two), every size moved by a
thousandth of itself, as `climb.zig` moves it. The whole runs that judge a slope are at reltol 1e-9; LOOSE=1 leaves them
their default, which changes no judgement. WORK names the folder for the decks, STEP another share.
"""
import os, pathlib, subprocess, sys
import numpy as np
from problems import ALL, CARDS, CORNERS, WORK

STEP = float(os.environ.get("STEP", "1e-3"))


def deck(problem, sizes):
    corner = dict(zip(("dn", "dp", "kn", "kp", "vsup"), CORNERS["tt"]))
    lines = ["sizing"] + [f".param {name}={value:.17g}" for name, value in [*zip(problem.names, sizes), *corner.items()]]
    return "\n".join(lines) + "\n" + CARDS + problem.body + ".op\n.ac dec 20 10 1g\n.noise v(out) vin lin 1 10k 10k\n" + """\
.meas ac gain find vdb(out) at=10
.meas ac fu when vdb(out)=0 fall=1
.meas ac pm find vp(out) when vdb(out)=0 fall=1
.meas noise nin find inoise_spectrum at=10k
""" + ("" if os.environ.get("LOOSE") else ".options reltol=1e-9 vntol=1e-12 abstol=1e-18\n") + ".end\n"


for name in ("miller5", "miller12", "folded22"):
    problem = ALL[name]
    random = np.random.default_rng(1)
    for point in range(3):
        sizes = problem.guess * np.exp(random.uniform(-0.2, 0.2, len(problem.guess)))
        sizes = np.clip(sizes, problem.least, problem.most)
        folder = pathlib.Path(WORK) / f"{name}-{point}"
        folder.mkdir(parents=True, exist_ok=True)
        paths = [folder / "point.cir"]
        paths[0].write_text(deck(problem, sizes))
        for j, size in enumerate(problem.names):
            beside = sizes.copy()
            beside[j] *= 1 + STEP
            paths.append(folder / f"{size}.cir")
            paths[-1].write_text(deck(problem, beside))
        done = subprocess.run([sys.argv[1], *map(str, paths)], capture_output=True, text=True)
        print(name, "point", point, flush=True)
        print(done.stdout + done.stderr[-1500:] if point == 0 or done.returncode else done.stdout.splitlines()[-1], flush=True)
