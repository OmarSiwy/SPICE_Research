#!/usr/bin/env python3
"""The core against the fastest ngspice there is for each case, on one
thread and on many: ngspice's two solvers (Sparse 1.3, its default, and KLU)
from its serial build and from its OpenMP build, and the core at the same
thread counts, all interleaved on one machine; one JSON record per case and
the tables out.

Usage (from this directory, after `./build.sh`; best alone on real cores):
    python3 -I fastest.py run [threads=1,16,32] [builds=stock] [runs=5] [slow=3] [logs=<folder>] <case>...
    python3 -I fastest.py table [logs=<folder>]
    # builds: stock (ngspice's own compiler flags), native (-O3 -march=native), or both by comma;
    # runs: rounds a case gets, slow: rounds once a round has taken over a minute

The gain is quoted against the fastest configuration of ngspice, named: on
one thread against its one-thread runs, on n against any run of up to n
threads, since a user may always take fewer. A round runs every
configuration once, starting at another one each time. After the first
round an ngspice configuration that took over twice the fastest of its
thread count is not run again: it cannot be the fastest, and its one time
is marked as such. Both programs report wall time (ngspice's
`misc_time.c`: `omp_get_wtime` and `CLOCK_MONOTONIC`): its analysis time
against the core's build plus run, as in `compare.py`, whose circuits,
decks and agreement this uses. ngspice's OpenMP covers the device loads of
BSIM4 and not its solvers.
"""
import json
import os
import re
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)  # `-I` leaves the script's own folder out
sys.dont_write_bytecode = True
import compare as c  # noqa: E402

ORACLE = "/home/claude/work/r4/oracle"
# Per build: ngspice's folder without OpenMP and with it (made as research/testbed/remote/setup.sh makes the first).
BUILDS = {"stock": ("ng", "ng-omp"), "native": ("ng-native", "ng-omp-native")}
SOLVERS = {"Sparse 1.3": "", "KLU": ".options klu"}
DROPPED_BEYOND = 2.0
SLOW_ROUND_SECONDS = 60.0


def configurations(threads, builds):
    """Every (label, binary, solver, threads) of ngspice."""
    rows = []
    for n in threads:
        for build in builds:
            binary = os.path.join(ORACLE, BUILDS[build][n > 1], "bin", "ngspice")
            rows += [(f"{build}, {solver}, {'OpenMP ' if n > 1 else ''}{n} thread{'s' if n > 1 else ''}", binary, solver, n) for solver in SOLVERS]
    return rows


def deck_of(description, out, solver, threads):
    """`compare.py`'s deck under another solver and thread count."""
    deck = description.ngspice_deck(out)
    if deck.count(".options klu\n") != 1 or deck.count("\n.control\n") != 1:
        raise SystemExit("compare.py's deck has changed: fastest.py cannot set the solver")
    deck = deck.replace(".options klu\n", SOLVERS[solver] + "\n" if SOLVERS[solver] else "")
    return deck.replace("\n.control\n", f"\n.control\nset num_threads={threads}\n") if threads > 1 else deck


def check_solver(result, solver):
    """Refuses a run that took another solver than the one asked for."""
    if ("Using KLU" in result["log"]) != (solver == "KLU"):
        raise SystemExit(f"asked ngspice for {solver}, its log says otherwise")


def counts(description, result):
    usage = result["rusage"]
    if description.analysis[0] != "tran":
        return {"iterations": usage.get("Total iterations")}
    return {"iterations": usage.get("Transient iterations"), "accepted": usage.get("Accepted timepoints"),
            "rejected": usage.get("Rejected timepoints")}


def one_run(description, text, row, work, name):
    """One fresh process of configuration `row`: its seconds and what to keep of it."""
    kind, _, binary, solver, n = row
    if kind == "core":
        result = c.run_core("release", text, work, name, n)
        return (result["build_ns"] + result["run_ns"][0]) * 1e-9, result
    out = os.path.join(work, "ng.txt")
    result = c.run_ngspice(binary, deck_of(description, out, solver, n), work, name)
    check_solver(result, solver)
    return c.ngspice_seconds(result)[1], {"answers": c.ngspice_answers(description, result, out),
                                          "counts": counts(description, result), "ladder": c.rung(result["log"])}


def too_slow(rows, times):
    """The ngspice configurations over `DROPPED_BEYOND` times the fastest of their thread count."""
    dropped = set()
    for n in {row[4] for row in rows}:
        group = [row[1] for row in rows if row[0] == "ngspice" and row[4] == n]
        best = min(times[label][0] for label in group)
        dropped |= {label for label in group if times[label][0] > DROPPED_BEYOND * best}
    return dropped


def measure(name, threads, builds, runs, slow):
    description = c.CASES[name]()
    record = {"case": name, "size": description.size(), "analysis": list(description.analysis), "threads": threads,
              "machine": c.machine() | {"lscpu": subprocess.run(["lscpu"], capture_output=True, text=True).stdout},
              "load_before": c.load(), "ngspice": {}, "core": {}}
    with tempfile.TemporaryDirectory() as work:
        c.watch_swinging(description, work, name)
        text = description.core_text()
        rows = [("ngspice", *row) for row in configurations(threads, builds)] + [("core", f"core, {n}", None, None, n) for n in threads]
        times, last, dropped, done = {row[1]: [] for row in rows}, {}, set(), 0
        while done < runs:
            started = time.perf_counter()
            for step in range(len(rows)):
                row = rows[(step + done) % len(rows)]
                if row[1] not in dropped:
                    seconds, last[row[1]] = one_run(description, text, row, work, name)
                    times[row[1]].append(seconds)
            dropped = dropped or too_slow(rows, times)
            done += 1
            if time.perf_counter() - started > SLOW_ROUND_SECONDS:
                runs = min(runs, slow)
        first = last[f"core, {threads[0]}"]
        for kind, label, _, solver, n in rows:
            result = last[label]
            entry = {"threads": n, "seconds": c.median_spread(times[label]), "dropped": label in dropped}
            if kind == "ngspice":
                entry |= {"solver": solver, "counts": result["counts"], "ladder": result["ladder"],
                          "core_agrees": c.compare(description, result["answers"], first)}
            else:
                entry |= {"same_bits_as_first": result["rows"] == first["rows"], "steps": result["steps"], "iterations": result["iterations"],
                          "status": result["status"], "evaluations": result["evaluations"], "plan": result["plan"]}
            record[kind][label] = entry
    record["load_after"] = c.load()
    return record


def gains(record):
    """Per thread count: the core's times, the fastest ngspice of up to that
    many threads by name with its times, and the ratio of the medians."""
    out = []
    for core in record["core"].values():
        n = core["threads"]
        name, best = min(((k, v) for k, v in record["ngspice"].items() if v["threads"] <= n), key=lambda kv: kv[1]["seconds"]["median"])
        out.append((n, core["seconds"], name, best["seconds"], best["seconds"]["median"] / core["seconds"]["median"]))
    return out


def spread(seconds):
    return f"{seconds['median'] * 1e3:,.4g} ({seconds['min'] * 1e3:,.4g} to {seconds['max'] * 1e3:,.4g})"


def table(records):
    for cpu in sorted({r["machine"]["cpu"] for r in records}):
        mine = [r for r in records if r["machine"]["cpu"] == cpu]
        print(f"\n**{cpu}**, {mine[0]['machine']['vcpus']} CPUs seen; ms, median (least to most).\n")
        print("| Case | Threads | Core | Fastest ngspice | Its time | Gain |\n|---|---|---|---|---|---|")
        for r in mine:
            for n, core, name, best, gain in gains(r):
                print(f"| `{r['case']}` | {n} | {spread(core)} | {name} | {spread(best)} | **{gain:.3g}** |")
        print("\nEvery configuration of ngspice, median ms (one run where marked *):\n")
        labels = list(dict.fromkeys(k for r in mine for k in r["ngspice"]))
        print("| Case | " + " | ".join(labels) + " | Core agrees with each | On VerA's slow path |\n|" + "---|" * (len(labels) + 3))
        for r in mine:
            cells = [f"{r['ngspice'][k]['seconds']['median'] * 1e3:,.4g}{'*' if r['ngspice'][k]['dropped'] else ''}" if k in r["ngspice"] else "-"
                     for k in labels]
            agree = all(v["core_agrees"]["agree"] for v in r["ngspice"].values())
            bits = all(v["same_bits_as_first"] for v in r["core"].values())
            core = next(iter(r["core"].values()))
            slow = (c.slow_path(core) or "none") if core["evaluations"] else "UNKNOWN"
            print(f"| `{r['case']}` | " + " | ".join(cells) + f" | {'yes' if agree else 'NO'}{'' if bits else ', workers DIFFER'} | {slow} |")


def main():
    mode, arguments = (sys.argv[1:2] or [""])[0], sys.argv[2:]
    settings = {k: v for k, v in (a.split("=", 1) for a in arguments if "=" in a)}
    names = [a for a in arguments if "=" not in a]
    logs = os.path.join(HERE, settings.pop("logs", os.path.join("logs", "fastest")))
    if mode == "table" and not names and not settings:
        table([json.load(open(os.path.join(at, f))) for at, _, files in sorted(os.walk(logs)) for f in sorted(files) if f.endswith(".json")])
        return 0
    builds = settings.get("builds", "stock").split(",")
    unknown = [n for n in names if n not in c.CASES] + [k for k in settings if k not in ("threads", "builds", "runs", "slow")] + \
        [b for b in builds if b not in BUILDS]
    if mode != "run" or not names or unknown:
        sys.stderr.write(__doc__ + (f"\nunknown: {' '.join(unknown)}\n" if unknown else ""))
        return 2
    threads = [int(n) for n in settings.get("threads", "1,16,32").split(",")]
    os.makedirs(logs, exist_ok=True)
    for name in names:
        record = measure(name, threads, builds, int(settings.get("runs", 5)), int(settings.get("slow", 3)))
        host = re.sub(r"\W+", "-", record["machine"]["cpu"])
        with open(os.path.join(logs, f"{name}.{host}.json"), "w") as handle:
            json.dump(record, handle, indent=1)
        for n, core, best_name, best, gain in gains(record):
            print(f"{name}: {n} threads, core {spread(core)} ms, ngspice {best_name} {spread(best)} ms, gain {gain:.3g}", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
