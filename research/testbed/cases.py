#!/usr/bin/env python3
"""The circuits of the testbed and ngspice's answers to them, made once.

    python3 cases.py [case ...]      make what is missing (all: about 10 minutes, 1.5 GB of scratch at most)
    python3 cases.py check           the stored decks and references against cases.json

A transient case leaves in $TESTBED_DATA/cases: `<case>.txt` (what the testbed reads), `<case>.ngspice` (stock ngspice
45.2 at its defaults, every node: the start and the grid to match), `<case>.fine` (ngspice at 1 ps and a tenth of the
tolerances: the judge of every error). An operating point leaves `<case>.op`, a sweep `<case>.ngspice`. The counts
ngspice reports and the hash of every file go into cases.json, which is in the repository.

The circuits are those of ../vs-ngspice/compare.py; the variants below are the testbed's.
"""
import hashlib
import json
import os
import struct
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(HERE, "..", "vs-ngspice"))
import compare  # noqa: E402

DATA = os.environ.get("TESTBED_DATA", "/home/claude/work/testbed-data")
RECORD = os.path.join(HERE, "cases.json")

# Group -> the fast cases (a batch) and the full ones (a verdict). `python3 run.py` uses the fast ones.
GROUPS = {
    "quiet": (["tran_chain_100", "tran_post_200"], ["tran_chain_1k", "tran_post_2k"]),
    "busy": (["ring_100", "logic_100", "sram_100", "sampler_100"], ["ring_1k", "logic_1k", "sram_1k", "sampler_1k"]),
    "truncation": (["logic_100_t50", "sampler_100_t50"], ["logic_1k_t50", "sampler_1k_t50"]),
    "linear": (["logic_100_rc", "mesh_100"], ["logic_1k_rc", "mesh_600"]),
    "large": (["sram_1k"], ["sram_10k"]),
    "op": (["op_chain_100", "op_mesh_1k", "ring_100", "logic_100", "sram_100", "sampler_100"], ["op_chain_1k", "op_mesh_1k", "ring_1k", "logic_1k", "sram_1k", "sampler_1k"]),
    "sweep": (["dc_sweep_64"], ["dc_sweep_64", "dc_sweep_1024"]),
}
TRANSIENT = ("quiet", "busy", "truncation", "linear", "large")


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


def describe(name):
    own = {"mesh_100": lambda: pulsed_mesh(8, 8), "mesh_600": lambda: pulsed_mesh(18, 18)}
    if name in own:
        return own[name]()
    if name.endswith("_rc"):
        return wires(describe(name[:-3]))
    if name.endswith("_t50"):
        return longer_steps(describe(name[:-4]), 50e-12)
    return compare.CASES[name]()


def write_table(path, rows):
    with open(path, "wb") as out:
        out.write(struct.pack("<qq", len(rows), len(rows[0]) - 1))
        for row in rows:
            out.write(struct.pack(f"<{len(row)}d", *row))


def digest(path):
    return hashlib.sha256(open(path, "rb").read()).hexdigest()[:16]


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
    with tempfile.TemporaryDirectory(dir=DATA) as work:
        for suffix in wanted:
            if os.path.exists(base + suffix) and suffix in entry["files"]:
                continue
            analysis = d.analysis
            if as_operating_point:
                d.analysis = ("op",)
            out = os.path.join(work, "out")
            run = compare.run_ngspice(compare.NGSPICE, d.ngspice_deck(out, fine=suffix == ".fine"), work, "deck")
            if kind == "op":
                values = compare.ngspice_answers(d, run, None)
                rows = [[0.0] + [values[f"v({n})"] for n in d.nodes]]
            else:
                rows = compare.ngspice_answers(d, run, out)
            d.analysis = analysis
            write_table(base + suffix, rows)
            entry["files"][suffix] = digest(base + suffix)
            usage = run["rusage"]
            if suffix == ".op":
                entry["op"] = {"iterations": int(usage["Total iterations"]), "ladder": compare.rung(run["log"])}
            elif kind == "dc":
                entry["dc"] = {"iterations": int(usage["Total iterations"]), "points": len(rows)}
            elif suffix == ".ngspice":
                entry["tran"] = {"steps": int(usage["Accepted timepoints"]) - 1, "rejected": int(usage["Rejected timepoints"]), "iterations": int(usage["Transient iterations"])}
            print(name, suffix, {k: v for k, v in entry.items() if k != "files"}, flush=True)
    entry["files"][".txt"] = digest(base + ".txt")
    json.dump(record, open(RECORD, "w"), indent=1, sort_keys=True)


def main():
    record = json.load(open(RECORD)) if os.path.exists(RECORD) else {}
    if sys.argv[1:] == ["check"]:
        bad = [name + suffix for name, entry in record.items() for suffix, want in entry["files"].items()
               if not os.path.exists(os.path.join(DATA, "cases", name + suffix)) or digest(os.path.join(DATA, "cases", name + suffix)) != want]
        print("\n".join(bad) or f"{len(record)} cases as recorded")
        return 1 if bad else 0
    for group, sizes in GROUPS.items():
        for name in [n for size in sizes for n in size]:
            if len(sys.argv) == 1 or name in sys.argv[1:]:
                make(name, group == "op", record)
    return 0


if __name__ == "__main__":
    sys.exit(main())
