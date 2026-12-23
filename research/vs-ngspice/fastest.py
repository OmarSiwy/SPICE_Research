#!/usr/bin/env python3
"""The core against the fastest ngspice there is, case by case: both on one
core, then both on two real cores, in turns on one machine. The table out.

Usage (from this directory; `runner.sh fastest` prepares a runner of GitHub's):
    python3 -I fastest.py run [cores=1,2] [builds=stock,native,v3] [runs=5] [slow=3] [logs=<folder>] <case>...
    python3 -I fastest.py table [logs=<folder>]
    # cases: those of ../testbed/cases.py, and the layouts (LAYOUTS) from their settled start
    # builds: ngspice's compiler flags: its own (stock), -O3 -march=native, -O3 -march=x86-64-v3
    # runs: rounds a case gets, slow: rounds once a round has taken over two minutes

*ngspice*, 45.2: KLU, each build of it serial and, on more than one core, with
OpenMP on that many threads too; and Sparse 1.3, its default solver, in its own
flags. The gain is over the fastest of them all, named; a serial build stays in
the race on two cores, since a user may always choose it. One that took over
twice the fastest of its cores is not run again: it cannot be the fastest
(marked *). Sparse 1.3 runs once on one core first; where that is over twice
KLU's it runs no more, and on the decks of WITHOUT_SPARSE never.
*The core*, three times: "default", as the planner runs it at this commit, and
"no replay", with every transistor evaluated at every iteration
(`bypass=none`), both compiled for the machine at hand; and "x86-64-v3", the
default compiled for any such machine, which races ngspice's builds that are
not for the machine at hand: equal compiler terms once more.
*Times.* Transient: ngspice's `Transient analysis time`; the core's run less
its operating point and its planning, scheduling and symbolic step, from the
build with the probe in, whose clock reads it pays for. Whole: ngspice's
`Total analysis time` (set-up, temperature, operating point, transient);
the core's circuit build and run, from the release build. Neither has the
reading of the deck or the writing of answers in it. A layout has no
operating point: both start at the settled state (`uic`).
*Places.* Every process is held to the cores it may use, each a real one
(one processor of a pair of siblings). A round runs every configuration
once, starting at another one each time.
*Accuracy*, beside every speed. Both at their defaults, against the testbed's
fine tables where a case has one (the decks in use: tenth.py): the worst error
at a program's own points over the watched nodes, and its root mean square; the
core's over ngspice's.
"""
import json
import os
import re
import statistics
import struct
import subprocess
import sys
import tempfile
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path[:0] = [HERE, os.path.join(HERE, "..", "testbed")]  # `-I` leaves the script's own folder out
import compare as c  # noqa: E402
import cases as testbed  # noqa: E402

DATA = os.path.join(testbed.DATA, "cases")
ORACLE = "/home/claude/work/r4/oracle"
# Per build: ngspice's folder without OpenMP and with it.
BUILDS = {"stock": ("ng", "ng-omp"), "native": ("ng-native", "ng-omp-native"), "v3": ("ng-v3", "ng-omp-v3")}
SOLVERS = {"Sparse 1.3": "", "KLU": "klu"}
LAYOUTS = ("digital_pll", "digital_pll_use", "caravel_clocking", "caravel_clocking_use")
WITHOUT_SPARSE = ("digital_pll_use", "caravel_clocking_use")
# Per row of the core: its pins, and the suffix of the driver's folder.
CORES = {"default": ((), ""), "no-replay": (("bypass=none",), ""), "x86-64-v3": ((), "-v3")}
WATCHED = 64
# Beside compare.py's two builds for the machine at hand, the same for any x86-64-v3 (`runner.sh fastest` makes them).
c.DRIVER.update({k + "-v3": os.path.join(HERE, "zig-out", k.replace("_", "-") + "-v3", "bin", "vs-driver") for k in ("release", "release_probe")})
# Volts of ngspice's worst error under which the watched nodes stand still, and an error says nothing.
IDLE = 1e-9
DROPPED_BEYOND = 2.0
SLOW_ROUND_SECONDS = 120.0
SETUP = ("schedule", "plan", "symbolic")


class Circuit:
    """A testbed case for both programs: `core` text, and ngspice's elements, start and transient line."""

    def __init__(self, name):
        self.name = name
        d = testbed.describe(name)
        self.nodes = list(d.nodes)
        self.watch = d.watch = spread_out(self.nodes)
        if d.analysis[0] != "tran":
            raise SystemExit(f"{name} is no transient")
        self.core = d.core_text()
        deck = d.ngspice_deck("OUT").splitlines()
        at = deck.index(".options klu")
        self.elements, self.tran = deck[:at], next(line for line in deck if line.startswith("tran "))
        self.transistors = len(d.transistors)


class Layout(Circuit):
    """A layout's campaign case, from its settled start, the first row of ngspice's own table."""

    def __init__(self, name):
        self.name = name
        lines = open(os.path.join(DATA, name + ".txt")).read().split("\n")
        self.nodes = [line.split()[1] for line in lines if line.startswith("node ")]
        self.watch = spread_out(self.nodes)
        with open(os.path.join(DATA, name + ".ngspice"), "rb") as table:
            _, columns = struct.unpack("<2q", table.read(16))
            start = struct.unpack(f"<{columns + 1}d", table.read(8 * (columns + 1)))[1:]
        lines = [line for line in lines if line.strip() and not line.startswith("watch")]
        cut = next(k for k, line in enumerate(lines) if line.startswith("tran"))
        begun = [f"start {n} {v!r}" for n, v in zip(self.nodes, start)]
        self.core = "\n".join(lines[:cut] + begun + lines[cut:] + ["watch " + " ".join(self.watch)]) + "\n"
        self.elements, geometry, made = ["* " + name] + [c.card(k)[0] for k in ("nch", "pch")], {}, 0
        for line in lines:
            w = line.split()
            made += 1
            if w[0] == "card":
                geometry[w[1]] = w[1].split("_")[0] + " " + " ".join(w[5:w.index("parameters")])
            elif w[0] == "vdc":
                self.elements.append(f"v{made} {w[1]} {w[2]} dc {w[3]}")
            elif w[0] == "vpulse":
                self.elements.append(f"v{made} {w[1]} {w[2]} pulse({' '.join(w[3:])})")
            elif w[0] in ("r", "c"):
                self.elements.append(f"{w[0]}{made} {w[1]} {w[2]} {w[3]}")
            elif w[0] == "m":
                self.elements.append(f"m{made} {w[2]} {w[3]} {w[4]} {w[5]} {geometry[w[1]]}")
            elif w[0] == "tran":
                self.tran = " ".join(w) + " uic"
        self.elements += [f".ic v({n})={v!r}" for n, v in zip(self.nodes, start)]
        self.transistors = sum(line.startswith("m ") for line in lines)


def spread_out(nodes):
    return nodes if len(nodes) <= WATCHED else [nodes[k * len(nodes) // WATCHED] for k in range(WATCHED)]


def deck_of(circuit, out, solver, threads):
    lines = circuit.elements + [f".options acct {SOLVERS[solver]}".rstrip(), ".control"]
    lines += [f"set num_threads={threads}"] if threads else []
    lines += ["set wr_singlescale", "set wr_vecnames", "option numdgt=17", circuit.tran, "rusage all"]
    return "\n".join(lines + [f"wrdata {out} " + " ".join(f"v({n})" for n in circuit.watch), "quit", ".endc", ".end"]) + "\n"


def real_cores():
    """One processor of each core this process may use, then their siblings."""
    first, later, seen = [], [], set()
    for cpu in sorted(os.sched_getaffinity(0)):
        at = f"/sys/devices/system/cpu/cpu{cpu}/topology/thread_siblings_list"
        core = open(at).read().strip() if os.path.exists(at) else str(cpu)
        (later if core in seen else first).append(cpu)
        seen.add(core)
    return first


def configurations(cores, builds, solvers):
    """Every (label, program, the core's pins or ngspice's folder, solver, OpenMP threads or 0, cores)."""
    rows = []
    for n in cores:
        rows += [(f"core {name} {n}", "core", how, None, 0, n) for name, how in CORES.items()]
        for build in builds:
            for solver in solvers if build == "stock" else ["KLU"]:
                rows.append((f"{build} {solver} serial {n}", "ngspice", BUILDS[build][0], solver, 0, n))
                if n > 1:
                    rows.append((f"{build} {solver} OpenMP {n}", "ngspice", BUILDS[build][1], solver, n, n))
    return rows


def held_to(cores, words, work):
    began = time.perf_counter()
    done = subprocess.run(["taskset", "-c", ",".join(map(str, cores)), *words], capture_output=True, text=True, cwd=work, check=False)
    if done.returncode:
        raise SystemExit(f"{' '.join(words)}: {done.stdout[-1500:]}\n{done.stderr[-1500:]}")
    return done.stdout + "\n" + done.stderr, time.perf_counter() - began


def run_core(circuit, cores, work, variant, pins):
    path, answers = os.path.join(work, circuit.name + ".txt"), os.path.join(work, "answers")
    if not os.path.exists(path):
        open(path, "w").write(circuit.core)
    held_to(cores, [c.DRIVER[variant], path, answers, f"workers={len(cores)}", "repeats=1", *pins], work)
    text = open(answers).read()
    out = c.parse_core(text)
    if out["status"] != "complete":
        raise SystemExit(f"the core on {circuit.name}: {out['status']}")
    out["ledger"] = {int(k): int(ns) for k, ns in re.findall(r"^ledger_row (\d+) (\d+)", text, re.M)}
    return out


def seconds_of_core(circuit, cores, work, how):
    """The transient alone and the whole, in seconds, and the release run."""
    pins, target = how
    release, probed = run_core(circuit, cores, work, "release" + target, pins), run_core(circuit, cores, work, "release_probe" + target, pins)
    ahead = sum(probed["ledger"].get(k, 0) for k in probed["ledger"] if k > 0) + sum(probed["regions"].get(r, [0, 0, 0])[2] for r in SETUP)
    return {"transient": (probed["run_ns"][0] - ahead) * 1e-9, "whole": (release["build_ns"] + release["run_ns"][0]) * 1e-9}, release


def seconds_of_ngspice(circuit, row, cores, work):
    _, _, folder, solver, threads, _ = row
    path, out = os.path.join(work, "deck.cir"), os.path.join(work, "out.txt")
    open(path, "w").write(deck_of(circuit, out, solver, threads))
    log, _ = held_to(cores, [os.path.join(ORACLE, folder, "bin", "ngspice"), "-b", path], work)
    if ("Using KLU" in log) != (solver == "KLU"):
        raise SystemExit(f"asked ngspice for {solver}, its log says otherwise")
    usage = {m[1]: float(m[2]) for m in re.finditer(r"^([A-Za-z][A-Za-z ,\-]+?)(?: \(seconds\))? = ([-+0-9.eE]+)\s*$", log, re.M)}
    rows = np.loadtxt(out, skiprows=1, ndmin=2)
    return {"transient": usage["Transient analysis time"], "whole": usage["Total analysis time"]}, {
        "rows": rows, "accepted": int(usage["Accepted timepoints"]), "rejected": int(usage["Rejected timepoints"]), "iterations": int(usage["Transient iterations"])}


def errors(circuit, rows):
    """The worst error at the rows' own times over the watched nodes, and its root mean square, in volts; None without a fine table."""
    path = os.path.join(DATA, circuit.name + ".fine")
    if not os.path.exists(path):
        return None
    with open(path, "rb") as file:
        points, columns = np.fromfile(file, np.int64, 2)
        table = np.memmap(path, np.float64, "r", 16, (int(points), int(columns) + 1))
        time_of = np.array(table[:, 0])
        rows = np.asarray(rows)
        away = np.column_stack([rows[:, 1 + k] - np.interp(rows[:, 0], time_of, np.array(table[:, 1 + circuit.nodes.index(n)])) for k, n in enumerate(circuit.watch)])
    return [float(np.abs(away).max()), float(np.sqrt((away ** 2).mean()))]


def apart(circuit, a, b):
    """Where two answers differ most along the waveform, each linear between its own points, at every time either has: volts, node, seconds; and the root mean square.
    Never row by row: the times of equal rows may differ (`logic_1k_t50` with replay: 4.7 ps on edges of 6 mV/ps, 31 mV by rows, 5.6 along the waveform)."""
    a, b = np.asarray(a), np.asarray(b)
    times = np.union1d(a[:, 0], b[:, 0])
    away = np.column_stack([np.interp(times, a[:, 0], a[:, k]) - np.interp(times, b[:, 0], b[:, k]) for k in range(1, a.shape[1])])
    row, column = divmod(int(np.abs(away).argmax()), away.shape[1])
    return {"worst": float(abs(away[row, column])), "node": circuit.watch[column], "time": float(times[row]), "rms": float(np.sqrt((away ** 2).mean()))}


def middle(values):
    return {"median": statistics.median(values), "least": min(values), "most": max(values), "runs": len(values)}


def measure(name, cores, builds, runs, slow):
    circuit = Layout(name) if name in LAYOUTS else Circuit(name)
    places = real_cores()
    if len(places) < max(cores):
        raise SystemExit(f"{len(places)} real cores here, {max(cores)} asked")
    rows = configurations(cores, builds, ["KLU"] if name in WITHOUT_SPARSE else list(SOLVERS))
    times, last, dropped, done = {row[0]: [] for row in rows}, {}, set(), 0
    with tempfile.TemporaryDirectory() as work:
        for build in ["stock"] if name not in WITHOUT_SPARSE and "stock" in builds else ():
            # Before the rounds: one run of each solver on one core says whether Sparse is worth the others.
            first = {row[3]: (row, *seconds_of_ngspice(circuit, row, places[:1], work)) for row in rows if row[0] in (f"{build} KLU serial {cores[0]}", f"{build} Sparse 1.3 serial {cores[0]}")}
            row, seconds, answers = first["Sparse 1.3"]
            if cores[0] == 1 and seconds["transient"] > DROPPED_BEYOND * first["KLU"][1]["transient"]:
                times[row[0]], last[row[0]] = [seconds], answers
                dropped |= {r[0] for r in rows if r[3] == "Sparse 1.3" and r[0].startswith(build + " ")}
        while done < runs:
            began = time.perf_counter()
            for step in range(len(rows)):
                row = rows[(step + done) % len(rows)]
                if row[0] in dropped:
                    continue
                at = places[:row[5]]
                seconds, last[row[0]] = seconds_of_core(circuit, at, work, row[2]) if row[1] == "core" else seconds_of_ngspice(circuit, row, at, work)
                times[row[0]].append(seconds)
            if not done:
                for n in cores:
                    group = [r[0] for r in rows if r[1] == "ngspice" and r[5] == n and times[r[0]]]
                    best = min(times[k][0]["transient"] for k in group)
                    dropped |= {k for k in group if times[k][0]["transient"] > DROPPED_BEYOND * best}
            done += 1
            if time.perf_counter() - began > SLOW_ROUND_SECONDS:
                runs = min(runs, slow)
    record = {"case": name, "transistors": circuit.transistors, "nodes": len(circuit.nodes), "machine": c.machine(), "real_cores": len(places), "load": c.load(),
              "times": {k: {w: middle([t[w] for t in v]) for w in ("transient", "whole")} | {"dropped": k in dropped} for k, v in times.items() if v}}
    theirs = last[f"{builds[0]} KLU serial {cores[0]}"]
    record["ngspice"] = {k: theirs[k] for k in ("accepted", "rejected", "iterations")} | {"error": errors(circuit, theirs["rows"])}
    record["core"] = {}
    for variant in CORES:
        ours = last[f"core {variant} {cores[0]}"]
        record["core"][variant] = {"steps": ours["steps"], "plan": ours["plan"], "evaluations": ours["evaluations"], "error": errors(circuit, ours["rows"]),
                                   "same_bits": all(last[f"core {variant} {n}"]["rows"] == ours["rows"] for n in cores),
                                   "apart": apart(circuit, ours["rows"], theirs["rows"])}
    return record


def gains(record, what):
    """Per variant of the core and number of cores: the core's times, the fastest ngspice by name and its times, the ratio of the medians."""
    out = {}
    for label, own in record["times"].items():
        if not label.startswith("core "):
            continue
        _, variant, n = label.split()
        rivals = ((k, v) for k, v in record["times"].items() if not k.startswith("core ") and k.endswith(" " + n) and not (variant == "x86-64-v3" and k.startswith("native ")))
        name, best = min(rivals, key=lambda kv: kv[1][what]["median"])
        out[variant, n] = (own[what], name.rsplit(" ", 1)[0], best[what], best[what]["median"] / own[what]["median"])
    return out


def over(record, variant):
    e, f = record["core"][variant]["error"], record["ngspice"]["error"]
    if not e or not f:
        return "no fine table"
    return f"{e[0] / f[0]:.3f}, {e[1] / f[1]:.3f}" if f[0] > IDLE else "idle nodes"


def shown(t):
    return f"{t['median'] * 1e3:,.4g} ({t['least'] * 1e3:,.4g} to {t['most'] * 1e3:,.4g})"


def table(records):
    for cpu in sorted({r["machine"]["cpu"] for r in records}):
        mine = [r for r in records if r["machine"]["cpu"] == cpu]
        print(f"\n**{cpu}**, {mine[0]['real_cores']} real cores, a shared machine; ms, median (least to most).")
        for what in ("transient", "whole"):
            print(f"\n{'Transient analysis' if what == 'transient' else 'Whole run: set-up, operating point and transient'}:\n")
            print("| Case | Transistors | Cores | The core | Its time | Fastest ngspice | Its time | Gain | Error over ngspice's: worst, rms |\n|---|---|---|---|---|---|---|---|---|")
            for r in mine:
                for (variant, n), (own, name, best, gain) in gains(r, what).items():
                    print(f"| `{r['case']}` | {r['transistors']:,} | {n} | {variant} | {shown(own)} | {name} | {shown(best)} | **{gain:.3g}** | {over(r, variant)} |")
        print("\nAccuracy, both at their defaults:\n\n| Case | The core | Steps, rejected, iterations | ngspice's | Worst error, mV: core, ngspice | Rms, mV | Core over ngspice, worst and rms | Core from ngspice along the waveform: worst, where, rms | Bits on every number of cores | On VerA's slow path |\n|" + "---|" * 10)
        for r in mine:
            for variant, own in r["core"].items():
                s, g, e, f = own["steps"], r["ngspice"], own["error"], r["ngspice"]["error"]
                cells = [f"{e[0] * 1e3:.4g}, {f[0] * 1e3:.4g}", f"{e[1] * 1e3:.4g}, {f[1] * 1e3:.4g}", f"{e[0] / f[0]:.3f}, {e[1] / f[1]:.3f}"] if e and f else ["no fine table"] * 3
                d = own["apart"]
                print(f"| `{r['case']}` | {variant} | {s['accepted']}, {s['rejected']}, {s['iterations']} | {g['accepted']}, {g['rejected']}, {g['iterations']} | " + " | ".join(cells) +
                      f" | {d['worst'] * 1e3:.2g} mV, `{d['node']}` at {d['time'] * 1e9:.4g} ns, {d['rms'] * 1e3:.2g} mV | {'equal' if own['same_bits'] else 'DIFFER'} | {c.slow_path(own) or 'none'} |")
        print("\nEvery configuration of ngspice, transient, median ms (one run where marked *):\n")
        labels = list(dict.fromkeys(k for r in mine for k in r["times"] if not k.startswith("core ")))
        print("| Case | " + " | ".join(labels) + " |\n|" + "---|" * (len(labels) + 1))
        for r in mine:
            print(f"| `{r['case']}` | " + " | ".join(f"{r['times'][k]['transient']['median'] * 1e3:,.4g}{'*' if r['times'][k]['dropped'] else ''}" if k in r["times"] else "-" for k in labels) + " |")


def main():
    mode, arguments = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    settings = {k: v for k, v in (a.split("=", 1) for a in arguments if "=" in a)}
    names = [a for a in arguments if "=" not in a]
    logs = os.path.join(HERE, settings.pop("logs", os.path.join("logs", "fastest")))
    if mode == "table" and not names and not settings:
        table([json.load(open(os.path.join(at, f))) for at, _, files in sorted(os.walk(logs)) for f in sorted(files) if f.endswith(".json")])
        return 0
    builds = settings.get("builds", "stock").split(",")
    unknown = [k for k in settings if k not in ("cores", "builds", "runs", "slow")] + [b for b in builds if b not in BUILDS]
    if mode != "run" or not names or unknown:
        sys.stderr.write(__doc__ + (f"\nunknown: {' '.join(unknown)}\n" if unknown else ""))
        return 2
    os.makedirs(logs, exist_ok=True)
    for name in names:
        record = measure(name, [int(n) for n in settings.get("cores", "1,2").split(",")], builds, int(settings.get("runs", 5)), int(settings.get("slow", 3)))
        host = re.sub(r"\W+", "-", record["machine"]["cpu"])
        with open(os.path.join(logs, f"{name}.{host}.json"), "w") as handle:
            json.dump(record, handle, indent=1)
        for what in ("transient", "whole"):
            for (variant, n), (own, best_name, best, gain) in gains(record, what).items():
                print(f"{name}, {what}, {n} core(s): core, {variant}, {shown(own)}, ngspice {best_name} {shown(best)} ms, gain {gain:.3g}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
