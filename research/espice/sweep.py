#!/usr/bin/env python3
"""One transient at many supply values, ESpice against our core: seconds of the whole batch, and how far the points' ends lie apart.
Usage: timed.sh [all] nix develop -c spice-env python3 research/espice/sweep.py <espice> <espice-sweep> <workers> <points> <case> <backend>[+lanes]...
ESpice gets one deck with `.step param`, a job a worker, and its own seconds of analyses and output (`run total`), without its
start and reading; a card run's first is dropped, for the driver compiles the kernels in it. Ours is the best of three runs of
the batch in one process, operating points included, as in ESpice. `ends` is the largest distance of a watched voltage at the end."""
import os
import re
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "vs-ngspice"))
import fastest  # noqa: E402
import numpy as np  # noqa: E402

espice, ours, workers, points, case, *ways = sys.argv[1:]
workers, points = int(workers), int(points)
first = int(os.environ.get("CPUS", "0-15").split("-")[0])
cpus = f"{first}-{first + workers - 1}"
LOW, HIGH = 1.0, 1.2
circuit = fastest.Circuit(case)


def plots(path):
    """Every plot's last row, by the order of the plots."""
    data, at, out = open(path, "rb").read(), 0, []
    while at < len(data):
        cut = data.index(b"Binary:\n", at)
        head = data[at:cut].decode()
        columns, rows = int(re.search(r"No. Variables: *(\d+)", head)[1]), int(re.search(r"No. Points: *(\d+)", head)[1])
        order = [line.split()[1].lower() for line in head.split("\nVariables:", 1)[1].strip().splitlines()[:columns]]
        body = cut + 8
        table = np.frombuffer(data, np.float64, columns * rows, body).reshape(rows, columns)
        at = body + table.nbytes
        value = re.search(r"Plotname:.*\(\w+=([-+.\deE]+)\)", head)
        out.append((float(value[1]) if value else None, rows, [table[-1][order.index(f"v({n.lower()})")] for n in circuit.watch]))
    return sorted(out, key=lambda plot: plot[0] or 0)


with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
    core, deck, raw = (os.path.join(work, n) for n in ("core", "deck.sp", "out.raw"))
    open(core, "w").write(circuit.core)
    supply = next(k for k, line in enumerate(circuit.elements) if re.match(r"v\S* vdd 0 ", line, re.I))
    lines = list(circuit.elements)
    lines[supply] = " ".join(lines[supply].split()[:3]) + " dc {vs}"
    open(deck, "w").write("\n".join(lines[:1] + [".param vs=1.2"] + lines[1:] + ["." + circuit.tran, f".step param vs {LOW} {HIGH} {(HIGH - LOW) / (points - 1)!r}", ".save " + " ".join(f"v({n})" for n in circuit.watch), ".end"]) + "\n")
    done = subprocess.run(["taskset", "-c", cpus, ours, core, f"workers={workers}", "repeats=3", "source=0", f"low={LOW}", f"high={HIGH}", f"points={points}"], capture_output=True, text=True, check=True).stdout
    best = min(float(s) for s in re.findall(r"^seconds (\S+)", done, re.M))
    mine = [line.split() for line in done.splitlines() if line.startswith("point")]
    failed = [p for p in mine if p[2] != "complete"]
    print(f"{case} x {points}, {workers} workers: ours {best:.3f} s, {len(failed)} failed, {sum(int(p[3]) for p in mine)} time points", flush=True)
    for way in ways:
        backend, _, lanes = way.partition("+")
        spent = []
        for _ in range(3):
            run = subprocess.run(["taskset", "-c", cpus, espice, "--backend", backend, f"--jobs={workers}", *(["--lanes"] if lanes else []), "--timing-in-depth", "--format=binary", "--tokenizer", "ngspice", "-b", "-r", raw, deck], capture_output=True, text=True, cwd=work,
                                 env=os.environ | {"ESPICE_THREADS": "1", "ESPICE_SOLVER_THREADS": "1", "ESPICE_GPU_STATS": "1"} | ({"ESPICE_LANES": "0"} if not lanes else {}))
            log = run.stdout + run.stderr
            total = re.search(r"run total[^:]*: ([\d.]+)ms", log)
            if run.returncode or not total:
                print(f"  ESpice {way}: exit {run.returncode}: {log[-600:]}")
                break
            spent.append(float(total[1]) / 1e3)
        if len(spent) < 3:
            continue
        theirs = plots(raw)
        apart = max(max(abs(float(a) - b) for a, b in zip(p[4:], q[2])) for p, q in zip(mine, theirs) if p[2] == "complete") if len(theirs) == points else float("nan")
        said = [line.strip() for line in log.splitlines() if re.search(r"gpu|note:|warn", line, re.I)][:4]
        print(f"  ESpice {way}: {min(spent[1:]):.3f} s ({' '.join(f'{s:.3f}' for s in spent)}), {min(spent[1:]) / best:.1f} times ours; {len(theirs)} plots, {sum(q[1] for q in theirs)} time points, ends {1e3 * apart:.2f} mV apart {said}", flush=True)
