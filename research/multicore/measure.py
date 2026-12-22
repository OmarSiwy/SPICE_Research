#!/usr/bin/env python3
"""The comparison of research/vs-ngspice at several core counts, on a host
with separate physical cores: per case, the core's release driver at each
worker count, stock ngspice with OpenMP at the same thread count, and
ngspice built without OpenMP, every process pinned (`taskset`) to the first
k physical cores of `cores.txt`; then one run of the probe driver per worker
count for the region split. One JSON record per case out.

The circuits, decks, answers and comparisons are `compare.py`'s own,
imported unchanged; only the binaries, the pinning and the thread counts are
set here. ngspice takes its OpenMP thread count from the front-end variable
`num_threads` (`cktsetup.c`: `omp_set_num_threads`, 2 when unset), not from
`OMP_NUM_THREADS`, so the deck sets it and the environment says the same.

Usage (in the container, from the repository root):
    python3 -I research/multicore/measure.py out=<dir> cores=<file> bin=<dir>
        [counts=1,2,4,8,16,32] [runs=5] [deadline=<unix seconds>] <case>...
"""
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
SPEC = importlib.util.spec_from_file_location("compare", os.path.join(HERE, "..", "vs-ngspice", "compare.py"))
compare = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(compare)


def options(arguments):
    found = {"counts": "1,2,4,8,16,32", "runs": "5", "deadline": "0"}
    cases = []
    for argument in arguments:
        key, sep, value = argument.partition("=")
        if sep:
            found[key] = value
        elif argument in compare.CASES:
            cases.append(argument)
        else:
            raise SystemExit(f"no case '{argument}'; the cases: {' '.join(compare.CASES)}")
    for key in ("out", "cores", "bin"):
        if key not in found:
            raise SystemExit(__doc__)
    return found, cases


def pin(cpus):
    return ["taskset", "-c", ",".join(str(c) for c in cpus)]


def with_threads(deck, threads):
    """The deck with ngspice's OpenMP thread count set before its analysis."""
    assert ".control\n" in deck
    return deck.replace(".control\n", f".control\nset num_threads={threads}\n", 1)


def run_ngspice(binary, deck, work, tag, cpus, threads):
    path = os.path.join(work, f"{tag}.cir")
    with open(path, "w") as handle:
        handle.write(deck)
    environment = dict(os.environ, OMP_NUM_THREADS=str(threads))
    started = time.perf_counter()
    done = subprocess.run(pin(cpus) + [binary, "-b", path], capture_output=True, text=True, cwd=work, env=environment)
    wall = time.perf_counter() - started
    if done.returncode != 0:
        raise RuntimeError(f"ngspice failed on {tag}:\n{done.stdout[-2000:]}\n{done.stderr[-2000:]}")
    fields = {}
    for line in done.stdout.splitlines():
        match = compare.re.match(r"^([A-Za-z][A-Za-z ,\-]+?)(?: \(seconds\))? = ([-+0-9.eE]+)\s*$", line.strip())
        if match:
            fields[match.group(1)] = float(match.group(2))
    return {"wall": wall, "rusage": fields, "log": done.stdout + "\n" + done.stderr}


def run_core(driver, text_path, work, tag, cpus, workers):
    answers = os.path.join(work, f"{tag}.{workers}.out")
    started = time.perf_counter()
    done = subprocess.run(pin(cpus) + [driver, text_path, answers, f"workers={workers}", "repeats=1"],
                          capture_output=True, text=True)
    wall = time.perf_counter() - started
    if done.returncode != 0:
        raise RuntimeError(f"the core failed on {tag} at {workers} workers: {done.stderr[-2000:]}")
    with open(answers) as handle:
        return compare.parse_core(handle.read()) | {"wall": wall}


def ngspice_record(runs, kind):
    summary = compare.ngspice_summary(runs, kind)
    summary.pop("device_loads", None)
    return summary


def measure(name, settings, cores, binaries, deadline):
    description = compare.CASES[name]()
    kind = description.analysis[0]
    counts = [k for k in settings["counts"] if k <= len(cores)]
    runs = settings["runs"]
    record = {"case": name, "size": description.size(), "analysis": list(description.analysis),
              "counts": counts, "cores": cores, "load_before": compare.load(), "runs_asked": runs}
    with tempfile.TemporaryDirectory() as work:
        serial_out = os.path.join(work, "serial.txt")
        serial_deck = with_threads(description.ngspice_deck(serial_out), 1)
        text_path = os.path.join(work, f"{name}.txt")
        with open(text_path, "w") as handle:
            handle.write(description.core_text())
        serial, omp, core = [], {k: [] for k in counts}, {k: [] for k in counts}
        omp_out = {k: os.path.join(work, f"omp{k}.txt") for k in counts}
        omp_deck = {k: with_threads(description.ngspice_deck(omp_out[k]), k) for k in counts}
        done = 0
        for _ in range(runs):
            if done > 0 and deadline and time.time() > deadline:
                break
            serial.append(run_ngspice(binaries["serial"], serial_deck, work, name + "_serial", cores[:1], 1))
            for k in counts:
                omp[k].append(run_ngspice(binaries["omp"], omp_deck[k], work, f"{name}_omp{k}", cores[:k], k))
                core[k].append(run_core(binaries["release"], text_path, work, name, cores[:k], k))
            done += 1
        record["runs"] = done
        serial_answers = compare.ngspice_answers(description, serial[-1], serial_out)
        record["ngspice_serial"] = ngspice_record(serial, kind)
        record["ngspice_omp"] = {}
        record["core"] = {}
        record["agreement"] = {}
        record["omp_against_serial"] = {}
        for k in counts:
            record["ngspice_omp"][k] = ngspice_record(omp[k], kind)
            record["ngspice_omp"][k]["openmp_line"] = [line for line in omp[k][-1]["log"].splitlines() if "OpenMP" in line][:2]
            record["omp_against_serial"][k] = compare.compare_ngspice(
                description, serial_answers, compare.ngspice_answers(description, omp[k][-1], omp_out[k]))
            record["core"][k] = compare.core_summary(core[k])
            record["agreement"][k] = compare.compare(description, serial_answers, core[k][-1])
        first = core[counts[0]][-1]["rows"]
        record["bitwise_across_workers"] = {k: core[k][-1]["rows"] == first for k in counts}
        record["probe"] = {}
        for k in counts:
            probed = run_core(binaries["release_probe"], text_path, work, name + "_probe", cores[:k], k)
            record["probe"][k] = {"regions": probed["regions"], "run_s": probed["run_ns"][0] * 1e-9,
                                  "iterations": probed["iterations"], "steps": probed["steps"]}
    record["load_after"] = compare.load()
    return record


def main():
    found, cases = options(sys.argv[1:])
    settings = {"counts": [int(k) for k in found["counts"].split(",")], "runs": int(found["runs"])}
    deadline = float(found["deadline"])
    with open(found["cores"]) as handle:
        cores = [int(v) for v in handle.read().split()]
    binaries = {
        "release": os.path.join(found["bin"], "vs-driver-release"),
        "release_probe": os.path.join(found["bin"], "vs-driver-release-probe"),
        "omp": os.path.join(found["bin"], "ngspice-omp"),
        "serial": os.path.join(found["bin"], "ngspice-serial"),
    }
    os.makedirs(found["out"], exist_ok=True)
    for name in cases:
        if deadline and time.time() > deadline:
            print(f"{name}: skipped, past the deadline", flush=True)
            continue
        started = time.time()
        try:
            record = measure(name, settings, cores, binaries, deadline)
        except RuntimeError as failure:
            print(f"{name}: FAILED {failure}", flush=True)
            continue
        record["seconds"] = time.time() - started
        with open(os.path.join(found["out"], f"{name}.json"), "w") as handle:
            json.dump(record, handle, indent=1)
        # Each case reaches the volume as it finishes, not only at the end.
        subprocess.run(["sync", found["out"]], check=False)
        summary(record)
    return 0


def summary(record):
    serial = record["ngspice_serial"]["analysis_s"]["median"]
    print(f"{record['case']}: runs {record['runs']} in {record['seconds']:.0f} s; ngspice serial {serial * 1e3:.2f} ms", flush=True)
    for k in record["counts"]:
        omp = record["ngspice_omp"][k]["analysis_s"]["median"]
        core = record["core"][k]["build_run_s"]["median"]
        print(f"  k={k}: core {core * 1e3:.2f} ms, ngspice omp {omp * 1e3:.2f} ms; ratio omp {omp / core:.2f}, "
              f"serial {serial / core:.2f}; agree {record['agreement'][k].get('agree')} "
              f"bitwise {record['bitwise_across_workers'][k]}", flush=True)


if __name__ == "__main__":
    sys.exit(main())
