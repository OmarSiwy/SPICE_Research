"""behind.py <driver> <folder of start.py> <name>...   the transient behind each of the two points, held against a careful run (a twentieth of the print step, tolerances
a thousandth), at the nodes the description watches: the largest and the root mean square over them, in mV."""
import os, re, subprocess, sys
import numpy as np

def table(path):
    lines = open(path).read().split("\n"); columns = next(l for l in lines if l.startswith("columns ")).split()[1:]
    return columns, np.array([[float(v) for v in l.split()[1:]] for l in lines if l.startswith("row ")])

for name in sys.argv[3:]:
    folder = os.path.join(os.path.abspath(sys.argv[2]), name); careful = os.path.join(folder, "careful"); os.makedirs(careful, exist_ok=True)
    text = open(os.path.join(folder, "whole.txt")).read()
    step = float(re.search(r"(?m)^tran (\S+)", text)[1])
    open(os.path.join(careful, "whole.txt"), "w").write(re.sub(r"(?m)^tran \S+", f"tran {step / 20:g}", text))
    done = subprocess.run([os.path.abspath(sys.argv[1]), "whole.txt", "answer.txt", "workers=4", "repeats=1", "accuracy.reltol=1e-6", "accuracy.vntol=1e-9", "accuracy.abstol=1e-15"], cwd=careful, capture_output=True, text=True)
    if done.returncode: print(name, "careful:", done.stderr[-300:]); continue
    columns, fine = table(os.path.join(careful, "answer.txt")); said = []
    for way in ("today", "start"):
        _, run = table(os.path.join(folder, way, "answer.txt"))
        off = np.stack([np.interp(fine[:, 0], run[:, 0], run[:, k]) - fine[:, k] for k in range(1, len(columns))])
        said.append(f"{way} {np.abs(off).max() * 1e3:.4f} worst, {np.sqrt((off ** 2).mean(1)).max() * 1e3:.4f} rms, {len(run)} points")
    print(f"{name}: against {len(fine)} careful points: " + "; ".join(said), flush=True)
