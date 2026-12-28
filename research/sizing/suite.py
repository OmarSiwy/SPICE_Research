"""The op-amp's decks for the conformance suite, their values from ngspice, one run a size.

    python3 suite.py FOLDER            FOLDER is the suite's tests/netlist; NGSPICE names the program
    python3 suite.py FOLDER best.json  also optimize/miller_opamp: best.json is what `sizing.py spread` wrote
"""
import hashlib, itertools, json, pathlib, re, struct, subprocess, sys, tempfile

from sizing import HERE, NGSPICE

SET = ".options reltol=1e-6 temp=27 tnom=27\n"
BODY = (HERE / "opamp.cir").read_text().split("\n", 1)[1]
NOTES, CARDS = BODY.split(".param ", 1)
CARDS = CARDS.split("\n", 1)[1]
SCALE = {"w1": "w1u*1u", "l1": "l1n*1n", "w6": "w6u*1u", "cc": "ccf*1f", "ibias": "ibn*1n"}
PLOT = {"op": "Operating Point", "ac": "AC Analysis", "noise": "Noise Spectral Density Curves"}
TIGHT = {"rtol": 1e-5, "atol": 1e-9}


def raw(path):
    """{plot name: {column: values}} of a binary raw file."""
    data, at, plots = path.read_bytes(), 0, {}
    while (end := data.find(b"Binary:\n", at)) >= 0:
        head = data[at:end].decode()
        variables, points = (int(re.search(rf"No\. {w}: *(\d+)", head)[1]) for w in ("Variables", "Points"))
        parts = 2 if "complex" in re.search(r"Flags: (.*)", head)[1] else 1
        names = [line.split()[1] for line in head.split("Variables:\n")[1].splitlines()[:variables]]
        numbers = struct.unpack_from(f"<{variables * points * parts}d", data, end + 8)
        take = lambda c: [numbers[(p * variables + c) * parts:(p * variables + c) * parts + parts] for p in range(points)]
        plots[re.search(r"Plotname: (.*)", head)[1]] = {n: [list(v) if parts == 2 else v[0] for v in take(c)] for c, n in enumerate(names)}
        at = end + 8 + 8 * variables * points * parts
    return plots


def reference(sizes, asks):
    with tempfile.TemporaryDirectory() as folder:
        folder = pathlib.Path(folder)
        units = " ".join(f"{re.match('[a-z0-9]+', e)[0]}={v}" for e, v in zip(SCALE.values(), sizes))
        given = " ".join(f"{k}={{{e}}}" for k, e in SCALE.items())
        (folder / "circuit.sp").write_text(f"* one size\n{SET}.param {units}\n.param {given}\n{CARDS}{asks}.end\n")
        subprocess.run([NGSPICE, "-n", "-b", "-r", "reference.raw", "circuit.sp"], cwd=folder, capture_output=True, check=True)
        return raw(folder / "reference.raw")


def plot(name, found, columns, rows=None):
    """One expected plot: `columns` of a raw plot, all its rows or the chosen ones."""
    pick = lambda v: v if rows is None else [v[r] for r in rows]
    made = {"name": name, "match": "exact" if rows is None else "selected_rows"}
    if rows is None:
        made["row_count"] = len(next(iter(found.values())))
    else:
        made["row_indices"] = rows
    if "frequency" in found:
        made["axis"] = {"name": "frequency", "values": [v[0] if isinstance(v, list) else v for v in pick(found["frequency"])], "atol": 1e-15, "rtol": 1e-8}
    short = {"i(vdd)": 1e-12, "onoise_spectrum": 0.0, "inoise_spectrum": 0.0}
    made["columns"] = {c: {"values": pick(found[c]), "rtol": TIGHT["rtol"], "atol": short.get(c, TIGHT["atol"])} for c in columns}
    return made


def write(folder, name, purpose, deck, expect, oracle):
    path = folder / f"{name}.sp"
    path.write_text(deck)
    digest = hashlib.sha256(deck.encode()).hexdigest()
    text = json.dumps({"schema_version": 1, "analysis": "ac", "purpose": purpose, "oracle": oracle | {"source_sha256": digest},
                       "expect": {"status": "success"} | expect | {"finite_values_required": True, "all_requested_analyses_must_complete": True},
                       "netlist_sha256": digest}, indent=1)
    text = re.sub(r"\[\s+([^\[\]{}]*?)\s+\]", lambda m: "[" + re.sub(r",\s+", ", ", m[1]) + "]", text)
    (folder / f"{name}.expected.json").write_text(text + "\n")
    print(path, len(text), "bytes of values")


def oracle(more=""):
    version = re.search(r"ngspice-(\S+)", subprocess.run([NGSPICE, "--version"], capture_output=True, text=True).stdout)[1]
    return {"kind": f"ngspice-{version}", "derivation": "Independent ngspice run of this circuit at reltol=1e-6. Stored binary raw doubles, selected by column name." + more,
            "command": "ngspice -n -b -r reference.raw circuit.sp"}


def swept(folder, name, title, purpose, values, frequencies, rows):
    """A deck with a .step card for each size of more than one value, its values from one ngspice run a combination."""
    asks = f".op\n.ac {frequencies}\n.noise v(out) vin lin 1 10k 10k\n"
    units = [re.match("[a-z0-9]+", e)[0] for e in SCALE.values()]
    moved = [(u, v) for u, v in zip(units, values) if len(v) > 1]
    deck = (f"* {title}\n* Oracle: ngspice, one run of the circuit a size, the sizes written as numbers.\n* Expected results: {name}.expected.json\n{NOTES}"
            f"* The sizes are stepped in um, nm, fF and nA, so that the names of the plots hold whole numbers.\n"
            f".param {' '.join(f'{u}={v[0]}' for u, v in zip(units, values))}\n.param {' '.join(f'{k}={{{e}}}' for k, e in SCALE.items())}\n{SET}{CARDS}{asks}"
            f".save v(t) v(d2) v(out) i(vdd) inoise_spectrum\n" + "".join(f".step param {u} list {' '.join(map(str, v))}\n" for u, v in moved) + ".end\n")
    plots = []
    for sizes in itertools.product(*values):
        found = reference(sizes, asks)
        label = ", ".join(f"{u}={s}" for u, s, v in zip(units, sizes, values) if len(v) > 1)
        plots += [plot(f"{PLOT['op']} ({label})", found[PLOT["op"]], ["v(t)", "v(d2)", "v(out)", "i(vdd)"]),
                  plot(f"{PLOT['ac']} ({label})", found[PLOT["ac"]], ["v(out)"], rows), plot(f"{PLOT['noise']} ({label})", found[PLOT["noise"]], ["inoise_spectrum"])]
    write(folder, name, purpose, deck, {"plots": plots}, oracle(" The circuit is run once a size, with the stepped values on its .param card."))


def main(root, best=None):
    root = pathlib.Path(root)
    sizes = (40, 500, 40, 1500, 10000)
    asks = ".op\n.ac dec 5 10 1g\n.noise v(out) vin dec 5 10 1g\n"
    found = reference(sizes, asks)
    deck = (f"* Two-stage Miller op-amp of BSIM4 transistors at one size: operating point, gain and phase, noise\n* Oracle: ngspice.\n"
            f"* Expected results: miller_opamp.expected.json\n{NOTES}.param w1=40u l1=0.5u w6=40u cc=1.5p ibias=10u\n{SET}{CARDS}{asks}.end\n")
    levels = [c for c in found[PLOT["op"]] if c.startswith("v(")] + ["i(vdd)"]
    write(root / "multi_analysis", "miller_opamp", "A two-stage Miller op-amp: operating point, open-loop response over eight decades and noise, from one deck.", deck,
          {"plots": [plot(PLOT["op"], found[PLOT["op"]], levels), plot(PLOT["ac"], found[PLOT["ac"]], ["v(out)", "v(d2)", "v(z)"]),
                     plot(PLOT["noise"], found[PLOT["noise"]], ["onoise_spectrum", "inoise_spectrum"])]}, oracle())
    swept(root / "variants", "step_miller_opamp", "Miller op-amp over nine sizes: input pair by bias current", "Two .step cards over a transistor circuit: .op, .ac and .noise at every combination.",
          [(20, 60, 180), (500,), (40,), (1500,), (5000, 10000, 20000)], "dec 5 10 1g", [0, 20, 25, 30, 35])
    swept(root / "stress", "sweep_miller_opamp_243", "Miller op-amp over 243 sizes: five sizes of three values each", "A raw sizing loop: 243 combinations of five sizes, each with .op, .ac and .noise.",
          [(20, 80, 320), (250, 700, 1800), (10, 40, 160), (500, 1500, 4500), (3000, 10000, 40000)], "dec 20 10 1g", [0, 80, 120, 140])
    if best:
        best = json.loads(pathlib.Path(best).read_text())
        text = (HERE / "optimize.cir").read_text()
        title, rest = text.split("\n", 1)
        deck = f"* {title}\n* Oracle: a search outside the simulator, no optimizer of any simulator.\n* Expected results: miller_opamp.expected.json\n{SET}{rest}"
        write(root / "optimize", "miller_opamp", "One search over the measures of .ac, .noise and .dc together: three wishes and two conditions, five sizes.", deck,
              {"plots": [], "checks": best["checks"]},
              {"kind": "exhaustive search", "derivation": f"The score, the sum of (weight (goal - result) / goal)^2 over the goals that do not hold, is {best['score']:.5f} at its least. "
               "Found outside any optimizer: all 16,807 combinations of seven values a size, then ever finer grids around each local best, and again from six of the places "
               "where 20 Gauss-Newton descents from random sizes had stopped; all eight end there within 1e-5 of score. The circuit was solved by circuit-spice, which agrees with ngspice 47 at "
               f"3,125 sizes. A tolerance is 1.25 times the furthest any combination of sizes with a score within {best['slack']:g} of the least lies from the best, and 0.1%."})


if __name__ == "__main__":
    main(*sys.argv[1:] or sys.exit(__doc__))
