#!/usr/bin/env python3
"""Does renewing (HF4) add to the total error on long steps? Many runs of the core with renewal and without it, for scatter.py.

    MATRIX_DATA=<folder> python3 renewal.py <driver> <case@f> runs=<n> part=<k>/<of> [<pin> ...]     one line of JSON a run

Of `runs` values of `share`, in equal steps from 0.8e-5 to 1.2e-5, this part takes every <of>th, with renew=25 and with renew=0.
The driver is vs-ngspice's from a build that takes `renew=` and `share=`. References and reading are long_steps.py's:
every node, read along the run's lines at every time of the finest reference; the reference halved until it holds still.
"""
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
for folder in (("vs-ngspice",), ("campaign", "matrix")):
    sys.path.insert(0, os.path.join(HERE, "..", *folder))
import compare  # noqa: E402
import judge  # noqa: E402
import long_steps  # noqa: E402
import numpy as np  # noqa: E402

REFERENCE = ("scale=0.1", "most_rounds=2000000")


def described(case, path):
    """The deck from its settled start, every node written out."""
    folder = os.path.join(judge.DATA, "cases")
    lines = open(os.path.join(folder, case + ".txt")).read().rstrip("\n").split("\n")
    nodes = [line.split()[1] for line in lines if line.startswith("node ")]
    start = judge.waveform(os.path.join(folder, case + ".ngspice"))[0, 1:]
    cut = next(i for i, line in enumerate(lines) if line.startswith("tran"))
    with open(path, "w") as out:
        out.write("\n".join(lines[:cut] + [f"start {node} {volts!r}" for node, volts in zip(nodes, map(float, start))] + lines[cut:]) + "\n")
    return nodes


def main():
    driver, name = sys.argv[1:3]
    options = dict(w.split("=", 1) for w in sys.argv[3:5])
    count, (part, parts) = int(options["runs"]), map(int, options["part"].split("/"))
    pins = sys.argv[5:]
    subprocess.run(["make", "-s", "-C", judge.TESTBED, f"BUILD={os.path.dirname(judge.BINARY)}"], check=True)
    case = long_steps.deck(name)
    wave = {k: os.path.join(judge.DATA, f"renewal.{os.getpid()}.{k}") for k in ("ngspice", "exact", "fine", "finer", "core", "deck", "answers")}
    nodes = described(case, wave["deck"])
    stock = judge.simulate(case, "fronts", [], wave["ngspice"])
    exact = judge.simulate(case, "fronts,ce-publish", [], wave["exact"])
    quarter = 0.25
    judge.simulate(case, "fronts,ce-publish", [*REFERENCE, f"longest_step_scale={quarter}"], wave["fine"])
    while True:
        quarter /= 2
        judge.simulate(case, "fronts,ce-publish", [*REFERENCE, f"longest_step_scale={quarter}"], wave["finer"])
        own, moved = (long_steps.apart(wave[k], wave["finer"]) for k in ("ngspice", "fine"))
        resolution = max(moved[0] / own[0], moved[1] / own[1])
        if resolution < 0.005 or quarter < long_steps.LEAST:
            break
        os.replace(wave["finer"], wave["fine"])
    print(json.dumps({"case": case, "idea": "exact", **{k: exact["counts"][k] for k in ("steps", "rejected", "iterations")}, "error": long_steps.apart(wave["exact"], wave["finer"]),
                      "ngspice_error": own, "ngspice_iterations": stock["counts"]["iterations"], "resolution": resolution}), flush=True)
    for k in range(part, count, parts):
        share = 0.8 + 0.4 * k / (count - 1)
        for renew in (25, 0) if k // parts % 2 else (0, 25):
            subprocess.run([driver, wave["deck"], wave["answers"], "workers=1", "repeats=1", *pins, f"share={share:.5f}e-5", f"renew={renew}"], check=True)
            with open(wave["answers"]) as handle:
                out = compare.parse_core(handle.read())
            rows, at = np.array(out["rows"]), {column: i for i, column in enumerate(out["columns"])}
            judge.cases.write_table(wave["core"], rows[:, [0, *(at[f"v({node})"] for node in nodes)]])
            steps = out["steps"]
            print(json.dumps({"case": case, "idea": f"core {' '.join(pins)} share={share:.5f}e-5 renew={renew}", "status": out["status"], "steps": steps["accepted"], "rejected": steps["rejected"], "iterations": sum(out["iterations"]),
                              "krylov": out.get("krylov"), "run_ms": round(out["run_ns"][0] / 1e6, 1), "error": long_steps.apart(wave["core"], wave["finer"])}), flush=True)
    for path in wave.values():
        if os.path.exists(path):
            os.remove(path)


if __name__ == "__main__":
    main()
