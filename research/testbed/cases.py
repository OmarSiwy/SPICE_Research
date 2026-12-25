#!/usr/bin/env python3
"""The circuits of the testbed and ngspice's answers to them, made once.

    python3 cases.py [case ...]      make what is missing (all: about an hour, 3 GB of scratch at most)
    python3 cases.py piece <case> <cap in ps> [rung]
                                     one of the runs behind a large case's fine table, kept until the table is made: a
                                     job of minutes where the whole takes half an hour
    python3 cases.py check           the stored decks and references against cases.json

A transient case leaves in $TESTBED_DATA/cases: `<case>.txt` (what the testbed reads), `<case>.ngspice` (stock ngspice
47 at its defaults, every node: the start and the grid to match), `<case>.fine` (ngspice at its most accurate, taken to a
step of zero: the judge of every error; fine.py says how, and how sure it is stands in cases.json). An operating point leaves `<case>.op`, a sweep `<case>.ngspice`. The counts
ngspice reports and the hash of every file go into cases.json, which is in the repository.

The circuits are those of ../vs-ngspice/compare.py; the variants below are the testbed's.
"""
import contextlib
import hashlib
import json
import os
import shutil
import sys
import tempfile

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "vs-ngspice"))
import compare  # noqa: E402
import fine  # noqa: E402

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
RECORD = os.path.join(HERE, "cases.json")

# Group -> the fast cases (a batch) and the full ones (a verdict). `python3 run.py` uses the fast ones.
GROUPS = {
    "quiet": (["tran_chain_100", "tran_post_200"], ["tran_chain_1k", "tran_post_2k"]),
    "busy": (["ring_100", "logic_100", "sram_100", "sampler_100"], ["ring_1k", "logic_1k", "sram_1k", "sampler_1k"]),
    "truncation": (["logic_100_t50", "sampler_100_t50"], ["logic_1k_t50", "sampler_1k_t50"]),
    "linear": (["logic_100_rc", "mesh_100"], ["logic_1k_rc", "mesh_600"]),
    "shuffled": (["tran_post_200_shuffled"], ["tran_post_200_shuffled"]),
    "large": (["logic_1k"], ["sram_10k"]),
    "edges": (["pulse_train"], ["pulse_train"]),
    "big": ([], ["logic_10k", "ring_10k", "tran_chain_10k"]),       # beside sram_10k: where the target is set
    "gain": (["opamp_loop", "opamp_open", "chain_analog"], ["opamp_loop", "opamp_open", "chain_analog"]),
    "attack": (["sleeper", "latch", "crossing", "snap", "crowd"], ["sleeper", "latch", "crossing", "snap", "crowd"]),
    "op": (["op_chain_100", "op_mesh_1k", "ring_100", "logic_100", "sram_100", "sampler_100"], ["op_chain_1k", "op_mesh_1k", "op_mesh_1k_shuffled", "ring_1k", "logic_1k", "sram_1k", "sampler_1k"]),
    "sweep": (["dc_sweep_64"], ["dc_sweep_64", "dc_sweep_1024"]),
}
# The matrix bench: sequences written by layouts.py.
MATRICES = {
    "busy": (["logic_1k", "sram_1k"], ["logic_1k", "sram_1k", "ring_1k", "sampler_1k"]),
    "shuffled": (["post_200_shuffled", "mesh_1k_shuffled"], ["post_200_shuffled", "mesh_1k_shuffled"]),
    "layout": (["gpio_control_block", "digital_pll", "caravel_clocking"], ["digital_pll", "mgmt_protect", "RAM128"]),
}
COMPULSORY = ("gain", "attack")     # no idea has a class of accuracy without them
TRANSIENT = ("quiet", "busy", "truncation", "linear", "shuffled", "large", "edges", "big") + COMPULSORY


def wires(d, segments=3):
    """Every gate that a transistor drives gets an RC wire: 100 ohm and 0.5 fF a segment."""
    gates = {t[2] for t in d.transistors}
    driven = {t[k] for t in d.transistors for k in (1, 3)}
    far = {}
    for node in sorted((gates & driven) - {s[1] for s in d.sources} - {"0"}):
        end = node
        for k in range(segments):
            wire = f"{node}_w{k}"
            d.r(end, wire, 100.0)
            d.c(wire, "0", 0.5e-15)
            end = wire
        far[node] = end
    d.transistors = [(t[0], t[1], far.get(t[2], t[2]), t[3], t[4]) for t in d.transistors]
    return d


def pulsed_mesh(rows, stages):
    """The bench's supply mesh with its coupled wires, its input switching: a thick matrix that changes everywhere."""
    d = compare.grid(rows, stages, 4)
    d.sources = [(n, p, m, ("pulse", compare.PULSE) if n == "vin" else kind, ac) for n, p, m, kind, ac in d.sources]
    return compare.with_analysis(d, ("tran", 10e-12, 1e-9))


def longer_steps(d, longest):
    """The same run with its largest step out of the way, so that truncation sets the steps."""
    return compare.with_analysis(d, ("tran", longest, d.analysis[2]))


def pulse_train():
    """An inverter behind 10 kohm and 10 fF under 13 pulses (52 corners), settled long before each: round 2's kind of
    deck, where the steps go into starting again after a corner."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, 0.5e-9, 50e-12, 50e-12, 1.95e-9, 4e-9)
    d.r("in", "a", 10e3)
    d.c("a", "0", 10e-15)
    d.inverter("a", "out")
    d.c("out", "0", 10e-15)
    return compare.with_analysis(d, ("tran", 1e-9, 52e-9))


# ---- decks that amplify a small error, and decks built to break an idea ----


def inverters(d, count, first="in", load=0.0, vdd="vdd"):
    previous = first
    for k in range(count):
        d.inverter(previous, f"o{k}", vdd=vdd)
        if load:
            d.c(f"o{k}", "0", load)
        previous = f"o{k}"


def sleeper():
    """Eight inverters that sleep for 4 ns while their supply creeps by 40 mV, then meet an edge of 1 ps."""
    d = compare.Description()
    d.vpulse("vdd", "vdd", "0", compare.SUPPLY, compare.SUPPLY - .04, .1e-9, 3.8e-9, 1e-12, 1e-9, 20e-9)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, 4e-9, 1e-12, 1e-12, .5e-9, 20e-9)
    inverters(d, 8)
    return compare.with_analysis(d, ("tran", 10e-12, 5e-9))


def latch():
    """Two latches let go 2 mV and 0.2 mV from their balance: the answer grows out of what the first iterates leave."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vsh", "sh", "0", compare.SUPPLY, 0.0, .3e-9, 20e-12, 20e-12, 20e-9, 40e-9)
    for k, offset in enumerate((2e-3, .2e-3)):
        a, b, m = f"a{k}", f"b{k}", f"m{k}"
        d.inverter(a, b)
        d.inverter(b, a)
        d.vdc(f"vo{k}", f"s{k}", "0", .55 + offset)
        d.vdc(f"vp{k}", m, "0", .55)
        d.m("nch", 3.2, a, "sh", f"s{k}", "0")
        d.m("nch", 3.2, b, "sh", m, "0")
        d.c(a, "0", 2e-15)
        d.c(b, "0", 2e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9))


def crossing():
    """Pass transistors between two capacitors driven against each other: Vds changes its sign eight times, and a held node
    waits 3 ns on its leakage."""
    d = compare.Description()
    d.vdc("von", "on", "0", compare.SUPPLY)
    d.vpulse("va", "a", "0", .2, .7, .05e-9, .3e-9, .3e-9, .2e-9, 1e-9)
    d.vpulse("vb", "b", "0", .7, .2, .15e-9, .3e-9, .3e-9, .2e-9, 1e-9)
    d.vpulse("vg", "g", "0", compare.SUPPLY, 0.0, 1e-9, 5e-12, 5e-12, 20e-9, 40e-9)
    for k, (gate, w) in enumerate((("on", .4), ("on", 1.6), ("g", .8))):
        d.r("a", f"x{k}", 2e3)
        d.r("b", f"y{k}", 2e3)
        d.m("nch", w, f"x{k}", gate, f"y{k}", "0")
        d.c(f"y{k}", "0", 5e-15)
        d.m("nch", .8, f"y{k}", "g", f"h{k}", "0")
        d.c(f"h{k}", "0", 2e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9))


def snap():
    """Gates that go from cut-off to strong inversion in 0.2 ps, into loads that hardly move meanwhile: the step falls
    to femtoseconds at every corner. (Pulses under some 50 ps are left out: there ngspice rejects 2 to 6 steps that the
    testbed takes, README.md.)"""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, .1e-9, .2e-12, .2e-12, .2e-9, .4e-9)
    for k, load in enumerate((1e-15, 10e-15, 50e-15)):
        d.inverter("in", f"o{k}")
        d.c(f"o{k}", "0", load)
        d.inverter(f"o{k}", f"p{k}")
    return compare.with_analysis(d, ("tran", 10e-12, 1e-9))


def crowd():
    """400 inverters asleep on one supply of 20 ohm and 0.2 pF, which 20 more shake: every sleeper's error lands in one node."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.0, compare.SUPPLY, .2e-9, 50e-12, 50e-12, .4e-9, 1e-9)
    d.vdc("vlow", "low", "0", .1)
    d.r("vdd", "rail", 20.0)
    d.c("rail", "0", .2e-12)
    for k in range(400):
        d.inverter("low", f"q{k}", vdd="rail")
    inverters(d, 20, vdd="rail", load=2e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 3e-9))


# Built to break a replay whose region of trust comes from what the device showed so far.
def opamp(closed):
    """The `iterations` batch's amplifier (its own.py): five transistors and a common-source stage, a follower or open."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vdc("vbias", "bias", "0", 0.55)
    minus = "out"
    if closed:
        d.vpulse("vin", "plus", "0", 0.55, 0.75, 0.2e-9, 20e-12, 20e-12, 1.8e-9, 4e-9)
    else:
        d.vpulse("vin", "plus", "0", 0.57, 0.63, 2e-9, 0.2e-9, 0.2e-9, 18e-9, 40e-9)
        d.vdc("vref", "minus", "0", 0.6)
        minus = "minus"
    d.m("nch", 3.2, "tail", "bias", "0", "0")
    d.m("nch", 3.2, "mirror", minus, "tail", "0")
    d.m("nch", 3.2, "first", "plus", "tail", "0")
    d.m("pch", 1.6, "mirror", "mirror", "vdd", "vdd")
    d.m("pch", 1.6, "first", "mirror", "vdd", "vdd")
    d.m("pch", 6.4, "out", "first", "vdd", "vdd")
    d.m("nch", 6.4 if closed else 4, "out", "bias", "0", "0")
    if closed:
        d.c("out", "zero", 10e-15)
        d.r("zero", "first", 1e3)
    d.c("out", "0", 5e-15)
    return compare.with_analysis(d, ("tran", 10e-12, 4e-9) if closed else ("tran", 0.1e-9, 40e-9))


def analog_chain():
    """The `iterations` batch's eight inverters at their threshold: a gain of 23 a stage."""
    d = compare.Description()
    d.vdc("vdd", "vdd", "0", compare.SUPPLY)
    d.vpulse("vin", "in", "0", 0.56, 0.572, 1e-9, 0.2e-9, 0.2e-9, 19e-9, 40e-9)
    inverters(d, 8)
    return compare.with_analysis(d, ("tran", 0.1e-9, 40e-9))


GAIN = {"opamp_loop": lambda: opamp(True), "opamp_open": lambda: opamp(False), "chain_analog": analog_chain}
ATTACK = {"sleeper": sleeper, "latch": latch, "crossing": crossing, "snap": snap, "crowd": crowd}


def describe(name):
    own = {**GAIN, **ATTACK, "pulse_train": pulse_train, "mesh_100": lambda: pulsed_mesh(8, 8), "mesh_600": lambda: pulsed_mesh(18, 18)}
    if name in own:
        return own[name]()
    if name.endswith("_rc"):
        return wires(describe(name[:-3]))
    if name.endswith("_t50"):
        return longer_steps(describe(name[:-4]), 50e-12)
    return compare.CASES[name]()


def write_table(path, table):
    with open(path, "wb") as out:
        np.array([table.shape[0], table.shape[1] - 1], np.int64).tofile(out)
        table.astype(np.float64).tofile(out)


def read_table(path):
    shape = np.fromfile(path, np.int64, 2)
    return np.fromfile(path, np.float64, offset=16).reshape(shape[0], shape[1] + 1)


def beside_ngspice(case, run):
    """To be called once before ngspice's seconds stand beside ours: `run` is given the word that keeps our waveform and runs our side. Every node of it is
    held against stock ngspice's table of the case, and a run that stands still where the other moves is refused (compare.refuse_still). Returns what `run` does."""
    with tempfile.TemporaryDirectory() as work:
        wave = os.path.join(work, "wave")
        done = run(f"waveform={wave}")
        compare.refuse_still(case, read_table(os.path.join(DATA, "cases", case + ".ngspice")).tolist(), read_table(wave).tolist())
    return done


PART = 1000  # nodes a `wrdata`: ngspice writes nothing for a line of 11,000


def in_parts(deck, out, nodes):
    """The deck with its one `wrdata` split, and the files it then writes."""
    parts = [nodes[k:k + PART] for k in range(0, len(nodes), PART)]
    files = [f"{out}.{k}" for k in range(len(parts))]
    lines = [f"wrdata {file} " + " ".join(f"v({n})" for n in part) for file, part in zip(files, parts)]
    return "\n".join(line if not line.startswith("wrdata ") else "\n".join(lines) for line in deck.split("\n")), files


def read_parts(files):
    tables = []
    for file in files:
        with open(file) as text:
            columns = len(text.readline().split())
            tables.append(np.fromfile(text, sep=" ").reshape(-1, columns))
    return np.hstack([tables[0]] + [t[:, 1:] for t in tables[1:]])


def digest(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()[:16]


def spread(name, work):
    """ngspice's least and most iterations for the same circuit under six node orders. A cold start can throw a chain to
    1e30 V, and then rounding decides the count: where these two differ, no program can be held to one number."""
    counts = []
    for seed in range(1, 7):
        d = compare.shuffled(describe(name), seed)
        d.watch, d.analysis = list(d.nodes), ("op",)
        run = compare.run_ngspice(compare.NGSPICE, d.ngspice_deck(os.path.join(work, "x")), work, "shuffled")
        counts.append(int(run["rusage"]["Total iterations"]))
    return [min(counts), max(counts)]


def is_made(path, entry):
    """Is this the fine table the record speaks of? One of 1 ps steps, as they were until 2026-12-22, has other points."""
    return "fine" in entry and int(np.fromfile(path, np.int64, 1)[0]) == entry["fine"]["points"]


def make(name, as_operating_point, record):
    d = describe(name)
    d.watch = list(d.nodes)
    folder = os.path.join(DATA, "cases")
    os.makedirs(folder, exist_ok=True)
    base = os.path.join(folder, name)
    text = d.core_text()
    if not os.path.exists(base + ".txt") or open(base + ".txt").read() != text:
        open(base + ".txt", "w").write(text)
    entry = record.setdefault(name, {"files": {}})
    kind = "op" if as_operating_point else d.analysis[0]
    wanted = {"op": [".op"], "dc": [".ngspice"], "tran": [".ngspice", ".fine"]}[kind]
    pieces = os.path.join(DATA, "pieces", name)
    with (contextlib.nullcontext(pieces) if os.path.isdir(pieces) else tempfile.TemporaryDirectory(dir=DATA)) as work:
        for suffix in wanted:
            if os.path.exists(base + suffix) and suffix in entry["files"] and (suffix != ".fine" or is_made(base + suffix, entry)):
                continue
            if suffix == ".fine":
                entry["fine"] = fine.make(d, read_table(base + ".ngspice"), base + suffix, work)
                entry["files"][suffix] = digest(base + suffix)
                print(name, suffix, entry["fine"], flush=True)
                continue
            analysis = d.analysis
            if as_operating_point:
                d.analysis = ("op",)
            out = os.path.join(work, "out")
            deck, files = in_parts(d.ngspice_deck(out), out, d.nodes)
            run = compare.run_ngspice(compare.NGSPICE, deck, work, "deck")
            if kind == "op":
                values = compare.ngspice_answers(d, run, None)
                rows = np.array([[0.0] + [values[f"v({n})"] for n in d.nodes]])
            else:
                rows = read_parts(files)
            d.analysis = analysis
            write_table(base + suffix, rows)
            entry["files"][suffix] = digest(base + suffix)
            usage = run["rusage"]
            if suffix == ".op":
                entry["op"] = {"iterations": int(usage["Total iterations"]), "ladder": compare.rung(run["log"]), "spread": spread(name, work)}
            elif kind == "dc":
                entry["dc"] = {"iterations": int(usage["Total iterations"]), "points": len(rows)}
            elif suffix == ".ngspice":
                entry["tran"] = {"steps": int(usage["Accepted timepoints"]) - 1, "rejected": int(usage["Rejected timepoints"]), "iterations": int(usage["Transient iterations"])}
            print(name, suffix, {k: v for k, v in entry.items() if k != "files"}, flush=True)
    if os.path.isdir(pieces) and "fine" in entry:
        shutil.rmtree(pieces)
    entry["files"][".txt"] = digest(base + ".txt")
    json.dump(record, open(RECORD, "w"), indent=1, sort_keys=True)


def main():
    record = json.load(open(RECORD)) if os.path.exists(RECORD) else {}
    if sys.argv[1:] == ["check"]:
        bad = [name + suffix for name, entry in record.items() for suffix, want in entry["files"].items()
               if not os.path.exists(os.path.join(DATA, "cases", name + suffix)) or digest(os.path.join(DATA, "cases", name + suffix)) != want]
        print("\n".join(bad) or f"{len(record)} cases as recorded")
        return 1 if bad else 0
    if sys.argv[1:2] == ["piece"]:
        name, cap = sys.argv[2], float(sys.argv[3]) * 1e-12
        d = describe(name)
        d.watch = list(d.nodes)
        folder = os.path.join(DATA, "pieces", name)
        os.makedirs(folder, exist_ok=True)
        done = fine.run(d, float(f"{cap:.12g}"), folder, 500, int(sys.argv[4]) if len(sys.argv) > 4 else 0)
        print(name, sys.argv[3], "ps", done[1:] if done else "finishes at no tolerance")
        return 0 if done else 1
    for group, sizes in GROUPS.items():
        for name in [n for size in sizes for n in size]:
            if len(sys.argv) == 1 or name in sys.argv[1:]:
                make(name, group == "op", record)
    return 0


if __name__ == "__main__":
    sys.exit(main())
