#!/usr/bin/env python3
"""Whole ESpice, our core and ngspice (KLU) on the same circuits, tolerances and transients, in turns on one core or several: seconds of the
transient, points, and the worst and rms error against the case's fine table.
Usage: timed.sh spice-env python3 research/espice/whole.py <espice> <vs-driver> [workers=1] [runs=3] <case>..."""
import os
import re
import statistics
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "vs-ngspice"))
import fastest  # noqa: E402
import numpy as np  # noqa: E402

options, words = {"workers": "1", "runs": "3"}, []
for word in sys.argv[1:]:
    key, equals, value = word.partition("=")
    if equals and key in options:
        options[key] = value
    else:
        words.append(word)
espice, driver, *cases = words
workers, first = int(options["workers"]), int(os.environ.get("CPUS", "0-15").split("-")[0])
cores = list(range(first, first + workers))


def raw(path, names):
    """The rows (time, then v(name) for each) of an ngspice binary raw file."""
    data = open(path, "rb").read()
    head, body = data.split(b"Binary:\n", 1)
    text = head.decode()
    columns, points = int(re.search(r"No. Variables: *(\d+)", text)[1]), int(re.search(r"No. Points: *(\d+)", text)[1])
    order = [line.split()[1].lower() for line in text.split("\nVariables:", 1)[1].strip().splitlines()[:columns]]
    table = np.frombuffer(body, np.float64, columns * points).reshape(points, columns)
    return table[:, [0] + [order.index(f"v({n.lower()})") for n in names]]


def of_espice(circuit, work):
    deck, out = os.path.join(work, "deck.sp"), os.path.join(work, "out.raw")
    lines = circuit.elements + ["." + circuit.tran, ".save " + " ".join(f"v({n})" for n in circuit.watch), ".end"]
    open(deck, "w").write("\n".join(lines) + "\n")
    began = time.perf_counter()
    done = subprocess.run(["taskset", "-c", ",".join(map(str, cores)), espice, "--backend", "cpu", "--timing-in-depth", "--format=binary", "--tokenizer", "ngspice", "-b", "-r", out, deck], capture_output=True, text=True, cwd=work,
                          env=os.environ | {"ESPICE_THREADS": str(workers), "ESPICE_SOLVER_THREADS": str(workers)}, check=False)
    whole = time.perf_counter() - began
    if done.returncode:
        raise SystemExit(f"ESpice on {circuit.name}: {done.stdout[-1500:]}\n{done.stderr[-1500:]}")
    return whole, raw(out, circuit.watch), done.stdout + done.stderr


def main():
    for name in cases:
        circuit = fastest.Layout(name) if name in fastest.LAYOUTS else fastest.Circuit(name)
        times, rows, log = {"ESpice": [], "core": [], "ngspice": []}, {}, ""
        with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
            for _ in range(int(options["runs"])):
                seconds, rows["ESpice"], log = of_espice(circuit, work)
                times["ESpice"].append(seconds)
                deck, answers = os.path.join(work, "core"), os.path.join(work, "answers")
                open(deck, "w").write(circuit.core)
                subprocess.run(["taskset", "-c", ",".join(map(str, cores)), driver, deck, answers, f"workers={workers}", "repeats=1"], check=True, capture_output=True)
                out = fastest.c.parse_core(open(answers).read())
                times["core"].append((out["build_ns"] + out["run_ns"][0]) * 1e-9)
                rows["core"] = out["rows"]
                took, out = fastest.seconds_of_ngspice(circuit, ("", "", "ng-omp" if workers > 1 else "ng", "KLU", workers if workers > 1 else 0, workers), cores, work)
                times["ngspice"].append(took["whole"])
                rows["ngspice"] = out["rows"]
        for who, taken in times.items():
            worst = fastest.errors(circuit, rows[who])
            print(f"{name:17} {who:8} {statistics.median(taken):8.3f} s, {statistics.median(taken) / statistics.median(times['core']):6.1f} times the core; {len(rows[who])} points; "
                  + (f"worst {1e3 * worst[0]:.2f} mV, rms {1e3 * worst[1]:.3f} mV" if worst else ""), flush=True)
        print("   ", " | ".join(line.strip() for line in log.splitlines() if "ms" in line)[:600])


main()
