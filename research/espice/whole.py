#!/usr/bin/env python3
"""Whole programs on the same circuits, tolerances and transients, in turns on one core or several: our core, ngspice 45.2 (KLU) and each rival
named, with seconds, points, and the worst and rms error against the case's fine table.
Usage: timed.sh spice-env python3 research/espice/whole.py <vs-driver> [workers=1] [runs=3] [espice=<program>] [vacask=<program>] [xyce=<program>]
       [ngspice2=<another ngspice>] [mpirun=<program>] [vacask+=<option>...] [xyce+=<package:option>...] [ngspice2+=<option>...] [free] <case>...
Seconds: ESpice the whole process; the others without reading the deck: our build and run, ngspice's total analysis, VACASK's elaboration and
analysis, Xyce's solvers alone (its set-up is mixed with its parser; `process` is the whole process). Every program gets ngspice's own bound
on a step (the print step, or a fiftieth of the run), unless `free`: then VACASK and Xyce choose theirs. research/rivals/README.md."""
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

options, words, more = {"workers": "1", "runs": "3", "espice": "", "vacask": "", "xyce": "", "ngspice2": "", "mpirun": "mpirun"}, [], {}
for word in sys.argv[1:]:
    key, equals, value = word.partition("=")
    if equals and key in options:
        options[key] = value
    elif equals and key.endswith("+"):
        more.setdefault(key[:-1], []).append(value)
    elif word == "free":
        more["free"] = True
    else:
        words.append(word)
driver, *cases = words
espice = options["espice"]
workers, first = int(options["workers"]), int(os.environ.get("CPUS", "0-15").split("-")[0])
cores = list(range(first, first + workers))


def raw(path, names, form="v({})"):
    """The rows (time, then v(name) for each) of an ngspice binary raw file."""
    data = open(path, "rb").read()
    head, body = data.split(b"Binary:\n", 1)
    text = head.decode()
    columns, points = int(re.search(r"No. Variables: *(\d+)", text)[1]), int(re.search(r"No. Points: *(\d+)", text)[1])
    order = [line.split()[1].lower() for line in text.split("\nVariables:", 1)[1].strip().splitlines()[:columns]]
    table = np.frombuffer(body, np.float64, columns * points).reshape(points, columns)
    return table[:, [0] + [order.index(form.format(n.lower())) for n in names]]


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


def held(words, work, environment=None):
    began = time.perf_counter()
    done = subprocess.run(["taskset", "-c", ",".join(map(str, cores)), *words], capture_output=True, text=True, cwd=work, env=os.environ | (environment or {}), check=False)
    if done.returncode:
        raise SystemExit(f"{words}: {done.stdout[-3000:]}\n{done.stderr[-1500:]}")
    return time.perf_counter() - began, done.stdout + done.stderr


def number(text, pattern):
    return float(re.search(pattern + r"\s*([-+0-9.eE]+)", text)[1])


def parts(circuit):
    """The circuit's cards, elements and initial voltages and nodesets, its nodes renamed n1, n2 ... in order (a layout's names hold any character), and its transient's step, end and longest step."""
    new = {"0": "0"} | {n.lower(): f"n{k + 1}" for k, n in enumerate(circuit.nodes)}
    cards, elements, begun, hints = [], [], [], []
    for line in circuit.elements:
        w = line.replace("(", " ( ").replace(")", " ) ").split()
        if line.startswith("*"):
            continue
        if w[0] == ".model":
            cards.append((w[1], w[2].lower(), [p.split("=") for p in w[4:-1] if not p.lower().startswith("level=")]))
        elif w[0] in (".ic", ".nodeset"):
            (begun if w[0] == ".ic" else hints).append((new[w[3].lower()], w[5].lstrip("=")))
        elif w[0][0] in "vrclm":
            count = 4 if w[0][0] == "m" else 2
            elements.append((w[0], [new[n.lower()] for n in w[1:1 + count]], w[1 + count:]))
        else:
            raise SystemExit(f"no way to write {line[:80]}")
    step, end = (float(v) for v in circuit.tran.split()[1:3])
    return cards, elements, begun, hints, step, end, min(step, end / 50), [new[n.lower()] for n in circuit.watch]


def of_vacask(circuit, work):
    cards, elements, begun, hints, step, end, longest, watch = parts(circuit)
    lines = [circuit.name] + [f'load "spice/{m}.osdi"' for m in ("bsim4v8", "resistor", "capacitor", "inductor")] + ["model v vsource", "model r sp_resistor", "model c sp_capacitor", "model l sp_inductor"]
    lines += [f"model {n} sp_bsim4v8 type={1 if kind == 'nmos' else -1} " + " ".join(f"{k.lower()}={v}" for k, v in ps) for n, kind, ps in cards]
    for name, nodes, rest in elements:
        at = f"{name} ({' '.join(nodes)}) "
        if name[0] == "v":
            lines.append(at + (f"v dc={rest[1]}" if rest[0] == "dc" else 'v type="pulse" ' + " ".join(f"{k}={v}" for k, v in zip(("val0", "val1", "delay", "rise", "fall", "width", "period"), rest[2:-1]))))
        else:
            lines.append(at + (" ".join(rest) if name[0] == "m" else f"{name[0]} {name[0]}={rest[0]}"))
    set_ = " ".join(["strictforce=0", *more.get("vacask", [])])
    pairs = lambda rows: "{" + ", ".join(f'"{n}", {v}' for n, v in rows) + "}"
    ic = (' icmode="uic" ic=' + pairs(begun) if begun else "") + (" nodeset=" + pairs(hints) if hints else "")
    bound = "" if "free" in more else f" maxstep={longest!r}"
    lines += ["control", f"  options {set_}", "  save " + " ".join(f"v({n})" for n in watch), f"  analysis t tran step={step!r} stop={end!r}{bound}{ic}", "  print stats", "endc", ""]
    open(os.path.join(work, "deck.sim"), "w").write("\n".join(lines))
    process, log = held([options["vacask"], "-sp", "-n", str(workers), "deck.sim"], work, {"OMP_PROC_BIND": "close", "OMP_PLACES": "cores"})
    counts = [int(number(log, w)) for w in ("Accepted timepoints:", "Rejected timepoints:", "NR solver iterations:")]
    return number(log, r"\n\s+Elaboration time:") + number(log, r"\n\s+Elapsed time:"), raw(os.path.join(work, "t.raw"), watch, "{}"), f"process {process:.3f} s; steps, rejected, iterations {counts}"


def of_xyce(circuit, work):
    # A nodeset goes as an initial condition: by `.nodeset` Xyce 7.10 starts the cells of `sram_100` in the state opposite to the one asked for.
    cards, elements, begun, hints, step, end, longest, watch = parts(circuit)
    lines = [circuit.name] + [f".model {n} {kind} (LEVEL=54 " + " ".join(f"{k}={v}" for k, v in ps) + ")" for n, kind, ps in cards]
    lines += [f"{name} {' '.join(nodes)} " + " ".join(rest) for name, nodes, rest in elements] + [f".ic v({n})={v}" for n, v in begun + hints]
    lines += [f".tran {step!r} {end!r}" + ("" if "free" in more else f" 0 {longest!r}") + (" uic" if begun else ""), ".options linsol klu_repivot=0"]
    lines += [".options " + value.replace(":", " ", 1) for value in more.get("xyce", [])] + [".print tran format=raw file=x.raw " + " ".join(f"v({n})" for n in watch), ".end", ""]
    open(os.path.join(work, "deck.cir"), "w").write("\n".join(lines))
    process, log = held(([options["mpirun"], "--oversubscribe", "--bind-to", "none", "-np", str(workers)] if workers > 1 else []) + [options["xyce"], "deck.cir"], work)
    counts = [int(re.findall(w + r":\s*(\d+)", log)[-1]) for w in ("Steps Taken", "Steps Attempted", "Jacobians Evaluated", "Residual Evaluations")]
    return number(log, "Total Simulation Solvers Run Time:"), raw(os.path.join(work, "x.raw"), watch), f"process {process:.3f} s; steps, failed, Jacobians, residuals {counts}"


def of_ngspice2(circuit, work):
    out = os.path.join(work, "second.txt")
    text = fastest.deck_of(circuit, out, "KLU", workers if workers > 1 else 0).replace(".options acct", ".options " + " ".join(more.get("ngspice2", [])) + " acct", 1)
    open(os.path.join(work, "second.cir"), "w").write(text)
    _, log = held([options["ngspice2"], "-b", "second.cir"], work)
    counts = [int(number(log, w + " =")) for w in ("Accepted timepoints", "Rejected timepoints", "Transient iterations")]
    return number(log, r"Total analysis time \(seconds\) ="), np.loadtxt(out, skiprows=1, ndmin=2), f"steps, rejected, iterations {counts}"


def main():
    rivals = {who: run for who, run in {"ESpice": of_espice, "VACASK": of_vacask, "Xyce": of_xyce, "ngspice2": of_ngspice2}.items() if options[who.lower()]}
    for name in cases:
        circuit = fastest.Layout(name) if name in fastest.LAYOUTS else fastest.Circuit(name)
        times, rows, logs = {who: [] for who in [*rivals, "core", "ngspice"]}, {}, {}
        with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
            for _ in range(int(options["runs"])):
                for who, run in rivals.items():
                    seconds, rows[who], logs[who] = run(circuit, work)
                    times[who].append(seconds)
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
        for who, log in logs.items():
            print("   ", who, " | ".join(line.strip() for line in log.splitlines() if "ms" in line or "steps," in line)[:600], flush=True)


main()
