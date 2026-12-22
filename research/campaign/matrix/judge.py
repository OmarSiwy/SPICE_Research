#!/usr/bin/env python3
"""A held factor against the exact solver on the same machine: counts, the worst solve, and how far the waveforms part.

    python3 judge.py <case,case,...> "<idea> [name=value ...]" ...     one line of JSON a run, and a table

A case is a name of the testbed, an attack or gain deck (attack_decks.py), a deck below, or a layout; a layout or `strong`
may end in `@<factor>`: every time of its deck times that factor, so that the longest step goes from 10 ps to 10 ps x factor.
The ideas keep ngspice's grid, so the exact solver's run on that grid is the converged answer of the linear part.
With ce-publish in the runs (`Y5c,ce-publish`) the exact solver has it too. The idea `static` is the testbed's own LU in another order: how far two exact solvers part.
"""
import json
import os
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TESTBED = os.path.join(HERE, "..", "..", "testbed")
sys.dont_write_bytecode = True
os.environ["TESTBED_DATA"] = DATA = os.environ.get("MATRIX_DATA", "/home/claude/work/testbed-data-matrix")
sys.path[:0] = [HERE, TESTBED]
import attack_decks  # noqa: E402
import cases  # noqa: E402
import compare  # noqa: E402
import numpy as np  # noqa: E402

LAYOUTS = ("gpio_control_block", "digital_pll", "caravel_clocking", "mgmt_protect", "RAM128", "housekeeping")
BINARY = os.path.join(DATA, "testbed-build", "testbed")
FRESH = "ratio=1e9 shelf=40 same_a=1.1 most=100"


def strong():
    """144 wide common-source stages, all in strong inversion, each driving the next through 200 ohm and coupled to its
    neighbours: gm of 5 to 10 mS off the diagonal, all on one side of it."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.70, 0.80, 0.1e-9, 50e-12, 50e-12, 0.45e-9, 1e-9)
    for i in range(12):
        for j in range(12):
            gate = "in" if j == 0 else f"w{i}_{j - 1}"
            d.m("nch", 8.0, f"d{i}_{j}", gate, "0", "0")
            d.r("vdd", f"d{i}_{j}", 300.0)
            d.r(f"d{i}_{j}", f"w{i}_{j}", 200.0)
            d.c(f"w{i}_{j}", "0", 5e-15)
            if i:
                d.c(f"w{i}_{j}", f"w{i - 1}_{j}", 5e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 1e-9))


def floating():
    """Nodes that no conductance reaches: two capacitors in series between a driven net and gates, twenty times."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, 0.1e-9, 20e-12, 20e-12, 0.45e-9, 1e-9)
    for k in range(20):
        d.c("in", f"f{k}", 4e-15)
        d.c(f"f{k}", f"g{k}", 4e-15)
        d.c(f"g{k}", "0", 1e-15)
        d.inverter(f"g{k}", f"o{k}")
        d.c(f"o{k}", "0", 2e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 1e-9))


OWN = {**attack_decks.GAIN, **attack_decks.ATTACKS, "strong": strong, "floating": floating}
shared = cases.describe
cases.describe = lambda name: OWN[name]() if name in OWN else shared(name)
cases.RECORD = os.path.join(DATA, "cases.json")


def scaled(name, factor):
    """`name` with every time of its sources and of its analysis times `factor`, from the same start."""
    made = f"{name}@{factor}"
    base = os.path.join(DATA, "cases", name)
    with open(os.path.join(DATA, "cases", made + ".txt"), "w") as out:
        for line in open(base + ".txt"):
            w = line.split()
            if w and w[0] == "vpulse":
                w[5:10] = [repr(float(v) * float(factor)) for v in w[5:10]]
            elif w and w[0] == "tran":
                w[1:3] = [repr(float(v) * float(factor)) for v in w[1:3]]
            out.write(" ".join(w) + "\n" if w and w[0] in ("vpulse", "tran") else line)
    with open(base + ".ngspice", "rb") as file:
        _, columns = np.fromfile(file, np.int64, 2)
        start = np.fromfile(file, np.float64, columns + 1)
    cases.write_table(os.path.join(DATA, "cases", made + ".ngspice"), start[None, :])
    return made


def ready(name):
    base, _, factor = name.partition("@")
    path = os.path.join(DATA, "cases", base)
    if not os.path.exists(path + ".ngspice"):
        if base in LAYOUTS:
            for program in ("designs.py", "settle.py"):
                subprocess.run([sys.executable, "-I", os.path.join(HERE, program), base], check=True, stdout=subprocess.DEVNULL)
        else:
            record = json.load(open(cases.RECORD)) if os.path.exists(cases.RECORD) else {}
            cases.make(base, False, record)
    return scaled(base, factor) if factor else base


def simulate(case, idea, settings, wave):
    base = case.partition("@")[0]
    order = os.path.join(HERE, "orders", base + ".metis.order")
    order = [f"order={order}"] if os.path.exists(order) and "~" not in case else [] if idea == "fronts" else ["order=amd"]
    named = [] if idea == "static" else [f"ideas={idea}", *order]
    done = subprocess.run([BINARY, "tran", case, f"data={DATA}", *named, *settings, f"waveform={wave}"], capture_output=True, text=True)
    return json.loads(done.stdout) if done.returncode == 0 else {"refused": done.stderr.strip()[-200:]}


def waveform(path):
    with open(path, "rb") as file:
        rows, columns = np.fromfile(file, np.int64, 2)
    return np.memmap(path, np.float64, "r", 16, (rows, columns + 1))


def main():
    names, runs = sys.argv[1].split(","), sys.argv[2:]
    subprocess.run(["make", "-s", "-C", TESTBED, f"BUILD={os.path.dirname(BINARY)}"], check=True)
    if not os.path.exists(os.path.join(DATA, "model")):
        os.symlink("/home/claude/work/testbed-data/model", os.path.join(DATA, "model"))
    for name in names:
        case = ready(name)
        exact_wave, wave = (os.path.join(DATA, f"{case}.{os.getpid()}.{k}") for k in ("exact", "idea"))
        exact = simulate(case, "fronts,ce-publish" if any("ce-publish" in r for r in runs) else "fronts", [], exact_wave)
        print(json.dumps({"case": case, "idea": "exact", **exact}), flush=True)
        for line in runs:
            idea, *settings = line.replace("FRESH", FRESH).split()
            result = simulate(case, idea, settings, wave)
            if "refused" in result or "refused" in exact:
                print(json.dumps({"case": case, "idea": line, "refused": result.get("refused", exact.get("refused"))}), flush=True)
                continue
            a, b = waveform(exact_wave), waveform(wave)
            same = a.shape == b.shape and np.abs(a[:, 0] - b[:, 0]).max() < 1e-20
            c, n = result["counts"], result["notes"]
            print(json.dumps({"case": case, "idea": line, "volts_apart": float(max(np.abs(a[k, 1:] - b[k, 1:]).max() for k in range(len(a)))) if same else None,
                              "iterations": [exact["counts"]["iterations"], c["iterations"]], "factors": c["factors"], "sweeps": c["solves"], "a_solve": round(c["solves"] / max(1, c["iterations"]), 2),
                              "worst_solve": n.get("most_directions"), "fallbacks": n.get("fallbacks", 0), "left": n.get("left"), "inverse": n.get("inverse_entries"), "stored": n.get("stored"), "rounds": c["rounds"], **{k: n[k] for k in ("applications", "most_applications", "held_entries", "given_up") if k in n}, "error": result.get("error"), "exact_error": exact.get("error")}), flush=True)
        for path in (exact_wave, wave):
            if os.path.exists(path):
                os.remove(path)


if __name__ == "__main__":
    os.makedirs(os.path.join(DATA, "cases"), exist_ok=True)
    main()
