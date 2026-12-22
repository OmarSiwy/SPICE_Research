#!/usr/bin/env python3
"""One run's outputs made small enough to carry back through a tool's text
(the shell here cannot reach Modal): per case, the medians, ranges and
per-run values that report.py reads, the plan's lines that name a choice,
the agreement and the probe's regions; beside them the host files, the
pool, the sibling test and the machine file. One tar.xz, base64 on
standard output, or the files themselves into a directory.

Usage: python3 -I compact.py <run dir> > bundle.b64
       python3 -I compact.py <run dir> <out dir>
"""
import base64
import io
import json
import os
import sys
import tarfile

KEEP_FILES = ["remote.log", "host.txt", "cpu.txt", "cores.txt", "siblings.tsv", "pool.tsv", "machine.zon", "build-ngspice.log"]
SPREAD = ("median", "min", "max", "values")
PLAN_FIELDS = ("threads", "lane_width", "solve_form", "evaluate", "factor", "ordering", "linear", "initialiser", "estimate")


def rounded(value):
    """Five significant digits: the clocks' resolution, not the floats'."""
    if isinstance(value, float):
        return float(f"{value:.5g}")
    if isinstance(value, list):
        return [rounded(v) for v in value]
    if isinstance(value, dict):
        return {k: rounded(v) for k, v in value.items()}
    return value


def spread(summary):
    return {key: rounded(summary[key]) for key in SPREAD if key in summary}


def compact_case(record):
    out = {key: rounded(record[key]) for key in ("case", "size", "analysis", "counts", "runs", "runs_asked", "seconds",
                                                  "load_before", "load_after", "agreement", "omp_against_serial",
                                                  "bitwise_across_workers") if key in record}
    serial = record["ngspice_serial"]
    out["ngspice_serial"] = {"analysis_s": spread(serial["analysis_s"]), "parse_s": spread(serial["parse_s"]),
                             "iterations": serial.get("iterations"), "accepted": serial.get("accepted"),
                             "solver": serial.get("solver")}
    out["ngspice_omp"] = {k: {"analysis_s": spread(v["analysis_s"]), "iterations": v.get("iterations")}
                          for k, v in record["ngspice_omp"].items()}
    out["core"] = {}
    for k, v in record["core"].items():
        plan = [" ".join(line.split()) for line in v.get("plan", []) if line.split()[0] in PLAN_FIELDS]
        out["core"][k] = {"build_run_s": spread(v["build_run_s"]), "build_s": spread(v["build_s"]),
                          "run_s": spread(v["run_s"]), "process_wall_s": spread(v["process_wall_s"]),
                          "iterations": v.get("iterations"), "steps": v.get("steps"), "status": v.get("status"),
                          "plan": plan}
    out["probe"] = {k: {"regions": {name: totals for name, totals in v["regions"].items() if any(totals)},
                        "run_s": rounded(v["run_s"])} for k, v in record["probe"].items()}
    return out


def bundle(run):
    files = {}
    for name in KEEP_FILES:
        path = os.path.join(run, name)
        if os.path.exists(path):
            with open(path, "rb") as handle:
                files[name] = handle.read()
    folder = os.path.join(run, "cases")
    if os.path.isdir(folder):
        for name in sorted(os.listdir(folder)):
            with open(os.path.join(folder, name)) as handle:
                record = json.load(handle)
            files[f"cases/{name}"] = json.dumps(compact_case(record), indent=0, separators=(",", ":")).encode()
    return files


def main():
    files = bundle(sys.argv[1])
    if len(sys.argv) > 2:
        for name, data in files.items():
            path = os.path.join(sys.argv[2], name)
            os.makedirs(os.path.dirname(path), exist_ok=True)
            with open(path, "wb") as handle:
                handle.write(data)
        return 0
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w:xz", preset=9) as archive:
        for name, data in sorted(files.items()):
            info = tarfile.TarInfo(name)
            info.size = len(data)
            info.mtime = 0
            archive.addfile(info, io.BytesIO(data))
    sys.stdout.write(base64.b64encode(buffer.getvalue()).decode() + "\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
