#!/usr/bin/env python3
"""Runs the circuits of circuits.tsv. Usage: python3 -I research/coverage/run.py <what> [<name>...]
tags     holds what circuits.tsv says of devices, sources, coils and size against the deck itself
decks    writes every deck, ngspice's (.cir) and the core's (.txt), into $COVERAGE/decks
reader   ngspice on a fetched netlist as it came against ngspice on our rendering of it: the check of fetched.py
working  runs ngspice once on each and says what its nodes do: a circuit that does not do its work measures nothing
$COVERAGE is /home/omare/Documents/Projects/Ongoing/spice-work/coverage by default, $NGSPICE the serial build of the oracle."""
import bisect
import csv
import os
import re
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path[:0] = [HERE, os.path.join(HERE, "..", "vs-ngspice")]
import blocks  # noqa: E402
import deck  # noqa: E402
import fetched  # noqa: E402
import user  # noqa: E402

ROOT = os.environ.get("COVERAGE", "/home/omare/Documents/Projects/Ongoing/spice-work/coverage")
ORACLE = os.environ.get("ORACLE", "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/r4/oracle")
CIRCUITS = list(csv.DictReader(open(os.path.join(HERE, "circuits.tsv")), delimiter="\t"))
OSDI = {"psp103": os.path.join(ROOT, "osdi", "psp103.osdi")}
FETCHED = {"power_grid_ibm": fetched.power_grid("ibmpg6"), "power_grid_ibm_tran": fetched.power_grid("ibmpg2t")}
# What a circuit is asked beside the analysis its function sets, by a short word for the file's name.
MORE = {
    "ldo_load_step": {"op": ("op",), "ac": ("ac", "vref", 20, 10.0, 1e8), "noise": ("noise", "vref", 10, 10.0, 1e6)},
    "bandgap": {"dc": ("dc", "vdd", 0.0, 5.0, 0.02)},
    "opamp_two_stage": {"op": ("op",), "ac": ("ac", "vin", 20, 1e3, 1e10), "noise": ("noise", "vin", 10, 1e3, 1e9)},
    "sense_amp_column": {"op": ("op",)},
    "jfet_preamp": {"op": ("op",), "ac": ("ac", "vin", 20, 1.0, 1e7), "noise": ("noise", "vin", 10, 10.0, 1e5)},
    "active_filter": {"ac": ("ac", "vin", 50, 10.0, 1e6)},
    "gilbert_mixer": {"noise": ("noise", "vrf", 10, 1e6, 1e10)},
    "lna_sige": {"op": ("op",), "noise": ("noise", "vin", 20, 1e8, 1e11)},
    "filter_bank_1k": {"op": ("op",), "ac": ("ac", "vin0", 20, 1e3, 1e10), "noise": ("noise", "vin0", 10, 1e3, 1e9)},
    "opamp_macromodel": {"op": ("op",), "ac": ("ac", "vin", 20, 1.0, 1e8)},
    "ecl_chain_1k": {"op": ("op",)}, "soi_ring": {"op": ("op",)}, "adder_monte_carlo": {"op": ("op",)}, "colpitts": {"op": ("op",)},
}


def decks(name):
    """(word, Deck) per analysis of a circuit, its own first; none if it is not written yet."""
    row = next((c for c in CIRCUITS if c["name"] == name and c["set"] != "have"), {"source": ""})
    make = fetched.circuitsim90(name) if row["source"].startswith("CircuitSim90") else FETCHED.get(name) or getattr(blocks, name, None) or getattr(user, name, None)
    if make is None:
        return
    d = make()
    yield d.analysis[0], d
    for word, analysis in MORE.get(name, {}).items():
        d = make()
        d.analysis = analysis
        if analysis[0] in ("op", "ac", "noise"):
            d.starts = []
        yield word, d


def names():
    return sys.argv[2:] or [c["name"] for c in CIRCUITS if c["set"] != "have"]


def ngspice(d, stem, binary="ng", seconds=600, **how):
    """One process: (seconds of its analysis, rows of numbers, log)."""
    out = stem + ".data"
    if os.path.exists(out):
        os.remove(out)
    with open(stem + ".cir", "w") as file:
        file.write(d.ngspice_text(out, osdi=[OSDI[k] for k, _ in d.models.values() if k in OSDI][:1], **how))
    try:
        done = subprocess.run([f"{ORACLE}/{binary}/bin/ngspice", "-b", stem + ".cir"], capture_output=True, text=True, timeout=seconds, cwd=os.path.dirname(stem))
    except subprocess.TimeoutExpired:
        return None, [], f"stopped after {seconds} s"
    log = done.stdout + done.stderr
    spent = re.search(r"^Total analysis time \(seconds\) = (\S+)", log, re.M)
    rows = [[float(v) for v in line.split()] for line in open(out).read().splitlines()[1:]] if os.path.exists(out) else []
    return float(spent[1]) if spent else None, rows, log


def steps_of(log):
    found = [re.search(rf"^{word} = (\d+)", log, re.M) for word in ("Accepted timepoints", "Rejected timepoints", "Transient iterations")]
    return [int(m[1]) if m else 0 for m in found]


FAMILY = {"bsim4va": "bsim4", "mos1": "mos_old", "mos2": "mos_old", "mos3": "mos_old", "psp103": "mos_new", "b3soidd": "soi", "b3soifd": "soi", "gummel_poon": "bipolar",
          "vbic13_4t": "bipolar", "diode": "diode", "jfet": "jfet", "vdmos": "power_mos", "asmhemt": "gan", "bsimcmg": "finfet"}
ELEMENT = {"l": "inductor", "k": "coupled", "e": "controlled", "g": "controlled", "b": "behavioural", "i": "current_source", "line": "line", "switch": "switch", "toggle": "digital"}


def seen_in(d):
    """What the deck itself says of the axes that a deck can tell."""
    kinds = {kind for kind, _, _ in d.items}
    cells = {"device=" + FAMILY[d.models[values[0]][0]] for kind, _, values in d.items if kind == "x"} | {"device=" + ELEMENT[k] for k in kinds if k in ELEMENT}
    shapes = {values[1][0] for kind, _, values in d.items if kind in "vi"}
    cells |= {"drive=" + {"sin": "sine", "exp": "pulse"}.get(s, s) for s in shapes if s != "dc"}
    cells |= {"unknowns=inductor_current"} if "l" in kinds else set()
    cells |= {"unknowns=controlled_branch"} if "e" in kinds else set()
    many = d.transistors() if d.transistors() * 5 >= len(d.nodes) else len(d.nodes)
    return cells | {"size=" + next((word for word, least in (("1M", 5e5), ("100k", 5e4), ("10k", 5e3), ("1k", 500), ("100", 50)) if many >= least), "10")}


def tags():
    for name in names():
        _, d = next(iter(decks(name) or ()), (None, None))
        row = next((c for c in CIRCUITS if c["name"] == name), None)
        if d is None or row is None:
            continue
        said, seen = set(row["is"].split()), seen_in(d)
        judged = {cell for cell in said if cell.split("=")[0] in ("device", "size") or cell in ("drive=pulse", "drive=sine", "drive=pwl", "unknowns=inductor_current", "unknowns=controlled_branch")}
        if judged != seen:
            print(f"{name}: said and not there {sorted(judged - seen)}, there and not said {sorted(seen - judged)}")


def reader():
    for name in names():
        d, stem = fetched.circuitsim90(name)(), os.path.join(ROOT, "try", name)
        original, dropped = [], False
        for line in open(os.path.join(fetched.ROOT, "circuitsim90", name + ".cir"), errors="replace").read().splitlines():
            if not line.lstrip().startswith("+"):
                dropped = re.match(r"\s*\.(print|plot|probe|width|tran|dc|options?|temp|end\s*$)", line, re.I)
            if not dropped:
                original.append(line)
        text = d.ngspice_text(stem + ".original")
        with open(stem + ".original.cir", "w") as file:
            file.write("\n".join(original) + "\n" + text[text.index(".control"):])
        done = subprocess.run([f"{ORACLE}/ng/bin/ngspice", "-b", stem + ".original.cir"], capture_output=True, text=True, cwd=os.path.dirname(stem))
        if not os.path.exists(stem + ".original"):
            print(f"{name}: ngspice does not run the original:", *[line for line in (done.stdout + done.stderr).splitlines() if "rror" in line][:2], flush=True)
            continue
        spent, rows, _ = ngspice(d, stem)
        theirs = [[float(v) for v in line.split()] for line in open(stem + ".original").read().splitlines()[1:]]
        # On the line between our points, but where a node moves fast (a volt in 1% of the run) and a point's place decides.
        apart, columns, times = 0.0, list(zip(*rows)), [row[0] for row in rows]
        for k in range(1, len(rows[0])):
            for t, value in ((row[0], row[k]) for row in theirs):
                at = min(max(bisect.bisect_left(times, t), 1), len(times) - 1)
                a, b = columns[k][at - 1], columns[k][at]
                if abs(b - a) < 0.05:
                    apart = max(apart, abs(value - (a + (b - a) * (t - times[at - 1]) / ((times[at] - times[at - 1]) or 1))))
        print(f"{name}: {len(theirs)} points, {len(rows)} of ours, at most {apart:.2g} apart, {spent} s", flush=True)


def working():
    os.makedirs(os.path.join(ROOT, "try"), exist_ok=True)
    for name in names():
        for word, d in decks(name) or ():
            try:
                began = time.time()
                spent, rows, log = ngspice(d, os.path.join(ROOT, "try", f"{name}.{word}"))
            except deck.Unsupported as error:
                print(f"{name}.{word}: ngspice cannot: {error}", flush=True)
                continue
            said = [line.strip() for line in log.splitlines() if re.search(r"error|singular|too small|no convergence|failed|aborted|unrecognized|unknown", line, re.I)]
            print(f"{name}.{word}: {'no time' if spent is None else f'{spent:.3f} s'} (wall {time.time() - began:.1f}), rows {len(rows)}, steps {steps_of(log)} {'; '.join(dict.fromkeys(said))[:200]}", flush=True)
            for k, node in enumerate(d.watch[:4] if rows else []):
                column = [row[k + 1] for row in rows if len(row) > k + 1]
                if column:
                    print(f"    {node:8} from {min(column):.4g} to {max(column):.4g}, last {column[-1]:.6g}", flush=True)


def write():
    folder = os.path.join(ROOT, "decks")
    os.makedirs(folder, exist_ok=True)
    for name in names():
        for word, d in decks(name) or ():
            stem = os.path.join(folder, f"{name}.{word}")
            for end, text in ((".cir", lambda: d.ngspice_text(name + ".data", osdi=[OSDI[k] for k, _ in d.models.values() if k in OSDI][:1])), (".txt", d.core_text)):
                try:
                    with open(stem + end, "w") as file:
                        file.write(text())
                except deck.Unsupported as error:
                    os.remove(stem + end)
                    print(f"{name}.{word}{end}: {error}")


if __name__ == "__main__":
    {"tags": tags, "decks": write, "reader": reader, "working": working}[sys.argv[1]]()
