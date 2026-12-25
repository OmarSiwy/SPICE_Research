#!/usr/bin/env python3
"""Runs the circuits of circuits.tsv. Usage: python3 -I research/coverage/run.py <what> [<name>...]
tags     holds what circuits.tsv says of devices, sources, coils and size against the deck itself
decks    writes every deck, ngspice's (.cir) and the core's (.txt), into $COVERAGE/decks
reader   ngspice on a fetched netlist as it came against ngspice on our rendering of it: the check of fetched.py
fine     ngspice at its most careful, once a deck, for the errors: $COVERAGE/fine; beside other work
other    the careful transient from the core's own operating point, for a circuit with two states (cram): a second reference
time     one piece of under five minutes of the timings: ngspice (Sparse and KLU, serial and OpenMP) and the core on 1, 2 and 4
         cores, a process a run, into $RESULTS/pending; `pieces.py` runs it inside `timed.sh` until all is done
summary  by kind of circuit: rows, median gains, who loses, who is wrong; of table.tsv, or of the tables named, on the rows they share
table    the results as research/coverage/TABLE.md and logs/table.tsv
judge    holds the table's judge against waves made here: one that stands still, one that is slow, one that starts late
working  runs ngspice once on each and says what its nodes do: a circuit that does not do its work measures nothing
$COVERAGE is /home/omare/Documents/Projects/Ongoing/spice-work/coverage by default, $NGSPICE the serial build of the oracle."""
import bisect
import collections
import csv
import glob
import gzip
import hashlib
import json
import math
import os
import re
import resource
import shutil
import statistics
import subprocess
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path[:0] = [HERE, os.path.join(HERE, "..", "vs-ngspice")]
import blocks  # noqa: E402
import compare  # noqa: E402
import currents_at  # noqa: E402
import deck  # noqa: E402
import fetched  # noqa: E402
import unseen  # noqa: E402
import user  # noqa: E402

ROOT = os.environ.get("COVERAGE", "/home/omare/Documents/Projects/Ongoing/spice-work/coverage")
ORACLE = os.environ.get("ORACLE", "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/r4/oracle")
CIRCUITS = list(csv.DictReader(open(os.path.join(HERE, "circuits.tsv")), delimiter="\t"))
OSDI = {"psp103": os.path.join(ROOT, "osdi", "psp103.osdi"), "bsimcmg": "/nix/store/w0z7nrbnj1f04qkk9kkig8r1s6ibfjaz-bsimcmg-osdi/bsimcmg.osdi"}
def layout_100k():
    d = deck.of_text(os.path.join(ROOT, "layout", "cases", "RAM128.txt"), "RAM128, its supply up and everything else at rest")
    d.starts, d.analysis = [("vdd", 1.2)], ("tran", 10e-12, 0.3e-9)
    return d


FETCHED = {"layout_100k": layout_100k, "power_grid_ibm": fetched.power_grid("ibmpg6"), "power_grid_ibm_tran": fetched.power_grid("ibmpg2t")}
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
    "ecl_chain_1k": {"op": ("op",)}, "soi_ring": {"op": ("op",)}, "schmitt_sweep": {"down": ("dc", "vin", 4.0, 0.0, -0.01)}, "adder_monte_carlo": {"op": ("op",)}, "colpitts": {"op": ("op",)},
    "opamp_741": {"ac": ("ac", "vin", 20, 1.0, 1e7)},
    "comparator_111": {"op": ("op",), "dc": ("dc", "vin", -0.02, 0.02, 0.0002)},
}

# The testbed's cases as research/testbed/cases.py and campaign/matrix write them.
CASES = os.environ.get("TESTBED_DATA", "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/testbed-data") + "/cases"


def decks(name):
    """(word, Deck) per analysis of a circuit, its own first; none if it is not written yet."""
    row = next((c for c in CIRCUITS if c["name"] == name), {"source": "", "set": ""})
    make = fetched.circuitsim90(name) if row["source"].startswith("CircuitSim90") else FETCHED.get(name) or getattr(blocks, name, None) or getattr(user, name, None) or getattr(unseen, name, None)
    if row["set"] == "have":
        make = lambda: deck.of(compare.CASES[name](), name) if name in compare.CASES else deck.of_text(os.path.join(CASES, name + ".txt"), name)
    if make is None:
        return
    d = make()
    d.bring_inside()
    yield d.analysis[0], d
    for word, analysis in MORE.get(name, {}).items():
        d = make()
        d.bring_inside()
        d.analysis = analysis
        if analysis[0] in ("op", "ac", "noise"):
            d.starts = []
        yield word, d


# The oracle is built without OSDI: a deck with a model of that kind runs on the packaged release 45, one thread.
OSDI_NGSPICE = os.environ.get("OSDI_NGSPICE", "/nix/store/mclawsglbgvysxshnl8rx09d1k7ld8bn-ngspice-45/bin/ngspice")


# ngspice's own source since release 47 (5314f238): it judges a bipolar with an area, whose base-collector current 47 multiplies by it twice (docs/DECISIONS.md M13).
HEAD = os.environ.get("NGSPICE_HEAD", "/home/omare/Documents/Projects/Ongoing/spice-work/rivals/ng48/bin/ngspice")


def names():
    return sys.argv[2:] or [c["name"] for c in CIRCUITS]


def ngspice(d, stem, binary="ng", seconds=600, **how):
    """One process: (seconds of its analysis, rows of numbers, log)."""
    out = stem + ".data"
    if os.path.exists(out):
        os.remove(out)
    with open(stem + ".cir", "w") as file:
        file.write(d.ngspice_text(out, osdi=[OSDI[k] for k, _ in d.models.values() if k in OSDI][:1], **how))
    program = OSDI_NGSPICE if any(k in OSDI for k, _ in d.models.values()) else HEAD if binary == "head" else f"{ORACLE}/{binary}/bin/ngspice"
    try:
        # To a file of at most 400 MB, for a run full of NaN prints a line for each until it is stopped; in 24 GB, for Sparse fills a grid of a million nodes.
        with open(stem + ".log", "w") as told:
            subprocess.run([program, "-b", stem + ".cir"], stdout=told, stderr=subprocess.STDOUT, timeout=seconds, cwd=os.path.dirname(stem), preexec_fn=lambda: [resource.setrlimit(kind, (most, most)) for kind, most in ((resource.RLIMIT_FSIZE, 400 << 20), (resource.RLIMIT_AS, 24 << 30))])
    except subprocess.TimeoutExpired:
        os.remove(stem + ".log")
        return None, [], f"stopped after {seconds:.0f} s"
    with open(stem + ".log", errors="replace") as told:
        told.seek(max(0, os.path.getsize(stem + ".log") - (1 << 20)))
        log = told.read()
    os.remove(stem + ".log")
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


LIMIT = 240  # seconds a process may take: no run that ever ended took over 150
ONCE = 20  # seconds from which on one process is enough
PIECE = 285  # seconds of a piece: others wait for the cores meanwhile
RESULTS = os.environ.get("RESULTS", os.path.join(ROOT, "results"))
MEMORY = "/dev/shm/coverage-timed"  # decks and answers of the timed runs, off the disk
DRIVER = os.environ.get("DRIVER", "/home/omare/Documents/Projects/Ongoing/spice-work/claude/work/bin/coverage/bin/vs-driver")


def cap_of(d):
    """ngspice's own longest step for a transient: the least of the print step and a fiftieth of the run, or the deck's."""
    _, step, end, *own = d.analysis
    return own[0] if own else min(step, end / 50)


def whole(d, rows):
    """Whether the rows reach the end of what was asked."""
    return bool(rows) and (d.analysis[0] != "tran" or rows[-1][0] > 0.999 * d.analysis[2])


# From the most careful to the least; a run that stops on its way (at a corner of a source, with tolerances this tight) goes to the next.
CAREFUL = ("reltol=1e-5 vntol=1e-8 abstol=1e-14 chgtol=1e-16 trtol=1", "reltol=1e-5 vntol=1e-7 trtol=1", "reltol=1e-4 vntol=1e-7 trtol=1", "trtol=1", "")


def careful(d, stem):
    """ngspice at the first of CAREFUL that reaches the end, in time steps of at most a tenth of its own longest: its KLU, then
    Sparse, for KLU does no noise and stops on a coil that starts at zero. The options come back as a fourth."""
    short = {"step_max": cap_of(d) / 10} if d.analysis[0] == "tran" else {}
    best = (None, [], "", "")
    short["binary"] = "head" if any(kind == "x" and d.models[v[0]][0] == "gummel_poon" and v[1].get("area", 1) != 1 for kind, _, v in d.items) else "ng"
    for options in CAREFUL:
        for solver in ("klu", "") if d.analysis[0] != "noise" else ("",):
            done = (*ngspice(d, stem, seconds=1500, options=options, solver=solver, **short), f"{options} {solver}{' head' * (short['binary'] == 'head')}".strip())
            if whole(d, done[1]):
                return done
            best = max(best, done, key=lambda run: len(run[1]))
            if done[0] is None:  # too large for that: ngspice as it comes, in a third of its longest step
                rough = "trtol=1"
                return (*ngspice(d, stem, seconds=3000, options=rough, solver="klu", **({"step_max": cap_of(d) / 3, "binary": short["binary"]} if "step_max" in short else {"binary": short["binary"]})), rough + " klu, a third")
    return best


def fine():
    folder = os.path.join(ROOT, "fine")
    os.makedirs(folder, exist_ok=True)
    for name in names():
        for word, d in decks(name) or ():
            stem = os.path.join(folder, f"{name}.{word}")
            if os.path.exists(stem + ".json"):
                continue
            try:
                spent, rows, log, how = careful(d, stem)
            except deck.Unsupported as error:
                continue
            with open(stem + ".json", "w") as file:
                json.dump({"seconds": spent, "rows": rows, "options": how, "whole": whole(d, rows), "said": "" if rows else log[-600:]}, file)
            for end in (".cir", ".data"):
                if os.path.exists(stem + end):
                    os.remove(stem + end)
            print(f"{name}.{word}: {spent} s, {len(rows)} rows, whole {whole(d, rows)}, {how}", flush=True)


def other():
    """The careful transients from the core's operating point, by nodesets or `uic`, for circuits whose memories nobody has written: `<name>.tran.other.json`.
    Only where `currents_at.py` finds both points in balance; else one of them is no state of the circuit but an error."""
    for name in names():
        stem, d = os.path.join(ROOT, "fine", f"{name}.tran.other"), dict(decks(name))["tran"]
        d.analysis, analysis, d.watch, watch = ("op",), d.analysis, list(d.nodes), d.watch
        text, d.analysis, d.watch = d.core_text(), analysis, watch
        with open(stem + ".txt", "w") as file:
            file.write(text)
        subprocess.run([DRIVER, stem + ".txt", stem + ".out", "workers=1", "repeats=1"], check=True, capture_output=True)
        point = {k: v for k, v in currents_at.answers(stem + ".out").items() if k.startswith("v(")}
        d.nodesets = [(n, point[f"v({n.lower()})"]) for n in d.nodes if f"v({n.lower()})" in point]
        distance = lambda rows: max(abs(a - point[f"v({n.lower()})"]) for a, n in zip(rows[0][1:], d.watch))
        # $HOLD for a circuit with nodes that no current reaches: a nodeset lets go of them, and the watched nodes do not show it.
        spent, rows, _, how = (None, [], "", "") if "HOLD" in os.environ else careful(d, stem)
        if not rows or distance(rows) > 1e-3:  # it left the point: held there, every node by `.ic` and `uic`
            d.nodesets, d.starts = [], d.nodesets
            spent, rows, _, how = careful(d, stem)
            how += ", uic"
        far = distance(rows)
        print(f"{name}: {spent} s, {len(rows)} rows, whole {whole(d, rows)}, starts within {far:.2g} V of the core's point, {how}", flush=True)
        with open(stem + ".json", "w") as file:
            json.dump({"seconds": spent, "rows": rows, "options": how + ", from the core's point", "whole": whole(d, rows), "said": ""}, file)
        for end in (".txt", ".out", ".cir", ".data"):
            if os.path.exists(stem + end):
                os.remove(stem + end)


def core(text, stem, workers, repeats, pins=(), limit=LIMIT):
    """The timing driver where it lies, as ngspice is run: a fresh copy, which `ab.py` makes, costs a first run 0.24 ms. Its own report, or why there is none."""
    answers = stem + f".{workers}.out"
    with open(stem + ".txt", "w") as file:
        file.write(text)
    if os.path.exists(answers):
        os.remove(answers)
    os.sched_setaffinity(0, cores(workers))
    try:
        done = subprocess.run([DRIVER, stem + ".txt", answers, f"workers={workers}", f"repeats={repeats}", *pins], capture_output=True, text=True, timeout=limit)
    except subprocess.TimeoutExpired:
        return {"status": f"over {limit:.0f} s", "rows": []}
    if done.returncode or not os.path.exists(answers):
        return {"status": "stopped: " + " ".join((done.stderr or f"exit code {done.returncode}").split("\n")[0].split())[:160], "rows": []}
    with open(answers) as file:
        out = compare.parse_core(file.read())
    os.remove(answers)
    return out


def cores(count):
    """The first `count` of the cores `timed.sh` gave."""
    first = int(os.environ["CPUS"].split("-")[0])
    return set(range(first, first + count))


def apart(kind, rows, truth):
    """How far `rows` are from the careful run: the most and the root mean square, over each node's own swing, the worst node's.
    A transient is read at 400 even times on the line between points; a sweep and an operating point row by row."""
    if not rows or not truth or kind == "tran" and (len(rows) < 2 or rows[-1][0] < 0.999 * truth[-1][0]):  # a run that stopped has none
        return None
    worst = [0.0, 0.0]
    columns, fine_columns = list(zip(*rows)), list(zip(*truth))
    times = [truth[0][0] + (truth[-1][0] - truth[0][0]) * (k + 0.5) / 400 for k in range(400)] if kind == "tran" else None
    if times is None and len(rows) != len(truth):
        return None
    for k in range(1, min(len(columns), len(fine_columns))):  # the core's reader watches the first 64
        a, b = (at(columns, k, times), at(fine_columns, k, times)) if times else (columns[k], fine_columns[k])
        swing = max(max(fine_columns[k]) - min(fine_columns[k]), 1e-3 if kind != "noise" else max(fine_columns[k]))
        if kind == "op":
            swing = 1.0  # volts
        off = [abs(x - y) / swing for x, y in zip(a, b)]
        worst = [max(worst[0], max(off)), max(worst[1], math.sqrt(sum(v * v for v in off) / len(off)))]
    return worst


def late(rows, k):
    """Column `k` over the second half of the run, as (time, value)."""
    middle = (rows[0][0] + rows[-1][0]) / 2
    return [(row[0], row[k]) for row in rows if row[0] >= middle]


def period(points):
    """The mean time between crossings upward of the middle of the range, and how many there are; none under three, and none of a node that
    moves by less than 1 mV. A crossing counts once the wave has been a tenth of its range under the middle, so that noise there is none."""
    values = [value for _, value in points]
    middle, tenth = (min(values) + max(values)) / 2, (max(values) - min(values)) / 10
    ups, below = [], False
    for (t, a), (u, b) in zip(points, points[1:]):
        below = below or a < middle - tenth
        if below and a < middle <= b:
            ups.append(t + (middle - a) * (u - t) / (b - a))
            below = False
    return ((ups[-1] - ups[0]) / (len(ups) - 1), len(ups)) if len(ups) > 2 and tenth > 1e-4 else (None, 0)


def moves(rows, truth):
    """What an rms cannot see of a transient, against the careful run over the second half: by how much of itself a node's swing is off, the
    worst watched node's (a swing under 1 mV counts as that much); and by how much of itself the period, at the node that crosses most, where
    the careful run swings through its middle three times or more. A circuit that stands still where it should swing is off by 1 in both."""
    if not rows or len(truth) < 3 or len(rows) < 3 or rows[-1][0] < 0.999 * truth[-1][0]:
        return None, None
    swing = lambda points: max(value for _, value in points) - min(value for _, value in points)
    places = range(1, min(len(rows[0]), len(truth[0])))
    fine = {k: late(truth, k) for k in places}
    off = max(abs(swing(late(rows, k)) - swing(fine[k])) / max(swing(fine[k]), 1e-3) for k in places)
    (length, _), node = max(((period(fine[k]), k) for k in places), key=lambda pair: pair[0][1])
    ours_ = period(late(rows, node))[0] if length else None
    return off, abs(ours_ / length - 1) if ours_ else 1.0 if length else None


def judge():
    """An oscillation of 1 V over a hundred periods: what is wrong with a run must show, and a late start alone must not."""
    wave = lambda length, late=0.0, high=1.0: [(t / 1e3, high * math.sin(2 * math.pi * (t / 1e3 - late) / length)) for t in range(100001)]
    near = lambda pair, swing, length: abs(pair[0] - swing) < 1e-3 and (pair[1] is None if length is None else abs(pair[1] - length) < 1e-3)
    truth = wave(1.0)
    assert near(moves(wave(1.0, 0.4), truth), 0, 0) and apart("tran", wave(1.0, 0.4), truth)[1] > 0.5
    assert near(moves(wave(1.02), truth), 0, 0.02) and near(moves(wave(1.0, high=0.8), truth), 0.2, 0)
    assert near(moves([(t, 0.7) for t, _ in truth], truth), 1, 1)
    assert near(moves([(t, 1e-9 * v) for t, v in truth], [(t, 1e-9 * v) for t, v in truth]), 0, None)
    still = verdict({"core": {"1": {"status": "complete"}}}, None, {"seconds": 1}, [0, 0.82], [0, 0.46], 1.0)
    assert still == "wrong" and verdict({"core": {"1": {"status": "complete"}}}, None, {"seconds": 1}, [0, 0.82], [0, 0.46], 0.0) == ""
    assert verdict({"core": {"1": {"status": "complete"}}}, None, {"seconds": 1}, [0, 0.82], [0, 0.46], 0.2, 0.3) == "both wrong"
    assert verdict({"core": {"1": {"status": "complete"}}}, ("KLU", {"seconds": 2}), {"seconds": 1}, [0, 0.02], [0, 0.009], 0.0, 0.0) == "ngspice wrong"
    assert wrong([0, 0.02], [0, 0.009]) and not wrong([0, 0.02], [0, 0.011]) and not wrong([0, 0.004], [0, 0.001]) and not wrong(None, None)
    print("the judge sees what it should")


def at(columns, k, times):
    out, j, t = [], 0, columns[0]
    for when in times:
        while j < len(t) - 2 and t[j + 1] < when:
            j += 1
        span = t[j + 1] - t[j]
        out.append(columns[k][j] + (columns[k][j + 1] - columns[k][j]) * ((when - t[j]) / span if span else 1))
    return out


def rows_of_core(d, out):
    """The core's rows in the order of the watch list, as ngspice's file has them."""
    named = out.get("columns")
    if not named or not out["rows"]:
        return []
    if d.analysis[0] == "noise":
        return [[row[0], row[1]] for row in out["rows"]]
    parts = 2 if out.get("complex") else 1
    if d.analysis[0] == "op":
        places = [named.index(f"v({n})") for n in d.watch]
        return [[0.0] + [row[k] for k in places] for row in out["rows"]]
    places = [named.index(f"v({n})") for n in d.watch]
    return [[row[0]] + [row[parts * k + p] for k in places for p in range(parts)] for row in out["rows"]]


SOLVERS = ("Sparse", "KLU")
# ngspice's `bypass=1` (off by default, TSKbypass = 0 in cktntask.c) skips a device whose voltages stood still, as our replay does: of a
# transient of MANY transistors the rival is the faster of both settings, where the judge does not call the skipping one's answer wrong.
SKIPS, MANY = "KLU bypass", 1000
WAYS = [("ngspice", solver + (f", {n}" if n > 1 else ""), n) for n in (1, 2, 4) for solver in (*SOLVERS, SKIPS)] + [("core", str(n), n) for n in (1, 2, 4)]


def by_ngspice(d, stem, word, tag, threads, limit):
    """One of ngspice's ways: its KLU or Sparse, serial or OpenMP. The middle of three processes, or one that takes over ONCE seconds."""
    solver, runs, rows, log = "klu" if tag.startswith("KLU") else "", [], [], ""
    os.sched_setaffinity(0, cores(threads))
    try:
        while len(runs) < 3 and (not runs or runs[-1] and runs[-1] < ONCE):
            spent, rows, log = ngspice(d, stem, binary="ng" if threads == 1 else "ng-omp", solver=solver, threads=threads if threads > 1 else 0, options="bypass=1" if tag.startswith(SKIPS) else "", seconds=limit)
            runs.append(spent)
    except deck.Unsupported as error:
        return {"seconds": None, "said": str(error), "steps": [0, 0, 0], "rows": []}
    said = [line.strip() for line in log.splitlines() if re.search(r"error|too small|no convergence|aborted|stopped", line, re.I)]
    kept = tag == SKIPS or tag == ("Sparse" if len(d.nodes) < 2000 else "KLU")
    return {"seconds": statistics.median(runs) if None not in runs else None, "runs": runs, "steps": steps_of(log), "said": "; ".join(said)[:200], "whole": whole(d, rows), "rows": rows if kept else []}


def by_core(d, stem, word, tag, threads, limit):
    """The core on `threads` cores, building included, each run a process of its own as ngspice's is: its first run counts."""
    try:
        text = d.core_text()
    except deck.Unsupported as error:
        return {"status": f"no way in: {error}", "seconds": None, "rows": []}
    if d.analysis[0] not in ("op", "tran") or len(d.watch) > 64:
        d.watch = d.watch[:64]
    runs, out = [], {}
    while len(runs) < 3 and (not runs or runs[-1] and runs[-1] < ONCE):
        out = core(text, stem, threads, 1, [f"noise={d.watch[0]}"] if word == "noise" else [], limit)
        runs.append((out["run_ns"][0] + out["build_ns"]) / 1e9 if "run_ns" in out else None)
    return {"status": out["status"], "seconds": statistics.median(runs) if None not in runs else None, "runs": runs, "stood in": d.stood_in, "rows": rows_of_core(d, out) if threads == 1 else [],
            **{key: out.get(key) for key in ("steps", "unknowns", "krylov", "continuation", "evaluations", "plan")}}


def driver():
    """The driver by its bytes, so that a row says which core it timed."""
    with open(DRIVER, "rb") as file:
        return hashlib.sha256(file.read()).hexdigest()[:12]


def due(r, d, name, word):
    """The ways of a row not taken yet, the likely fastest of ngspice's first; what cannot win or cannot end is written off."""
    first = SOLVERS if len(d.nodes) < 2000 else SOLVERS[::-1]
    for side, tag, threads in sorted(WAYS, key=lambda way: (way[0] == "core", way[2], way[0] == "ngspice" and way[1].split(",")[0] != first[0])):
        serial = [r["ngspice"].get(solver) for solver in SOLVERS]
        if tag in r[side] or tag.startswith(SKIPS) and (word != "tran" or d.transistors() < MANY):
            continue
        if side == "ngspice" and threads > 1 and None not in serial and not any(way["seconds"] for way in serial):
            r[side][tag] = {"seconds": None, "steps": [0, 0, 0], "said": "not tried: neither ends on one thread", "rows": []}
            continue
        yield side, tag, threads


def timed():
    """One piece: rows taken up where the last piece left them, until PIECE seconds would not hold the next way. Into `pending`, which
    `pieces.py` keeps where `timed.sh` says that nobody disturbed it. Says `all done` when nothing is left."""
    began, pending = time.time(), os.path.join(RESULTS, "pending")
    shutil.rmtree(pending, ignore_errors=True)
    os.makedirs(pending)
    os.makedirs(MEMORY, exist_ok=True)
    before = lambda name, word, side, tag: next((json.load(open(path))[side].get(tag.replace("2", "4"), {}).get("seconds") for path in [os.path.join(ROOT, "results", f"{name}.{word}.json")] if os.path.exists(path)), None)
    for name in names():
        if os.path.exists(os.path.join(RESULTS, name + ".done")):
            continue
        for word, d in decks(name) or ():
            path = os.path.join(RESULTS, f"{name}.{word}.json")
            r, waves = (json.load(open(path)), json.load(gzip.open(path[:-4] + "waves.gz", "rt"))) if os.path.exists(path) else (
                {"driver": driver(), "commit": open(DRIVER + ".commit").read().strip(), "transistors": d.transistors(), "nodes": len(d.nodes), "ngspice": {}, "core": {}, "stood in": []}, {"ngspice": {}, "core": {}})
            assert r["driver"] == driver(), f"{path} is another driver's: a table has one"
            full = False
            for side, tag, threads in due(r, d, name, word):
                fastest = min((way["seconds"] for way in r["ngspice"].values() if way["seconds"]), default=None)
                limit = min(LIMIT, 1.1 * fastest + 5) if side == "ngspice" and fastest else LIMIT  # the fastest is wanted
                likely = before(name, word, side, tag) or limit
                left = PIECE - (time.time() - began)
                full = min(limit, likely * (3.3 if likely < ONCE else 1.3)) > left - 3 and left < PIECE - 20
                if full:
                    break
                way = (by_ngspice if side == "ngspice" else by_core)(d, os.path.join(MEMORY, f"{name}.{word}"), word, tag, threads, min(limit, left))
                waves[side][tag] = way.pop("rows")
                r["stood in"] = way.pop("stood in", r["stood in"])
                r[side][tag] = way
                print(f"{name}.{word}: {side} {tag}: {way['seconds']} s {way.get('status', way.get('said', ''))}", flush=True)
            with open(os.path.join(pending, os.path.basename(path)), "w") as file:
                json.dump(r, file, indent=1)
            with gzip.open(os.path.join(pending, os.path.basename(path)[:-4] + "waves.gz"), "wt", compresslevel=1) as file:
                json.dump({side: {tag: rows for tag, rows in tags.items() if rows} for side, tags in waves.items()}, file)
            for end in (".cir", ".data", ".txt"):
                if os.path.exists(os.path.join(MEMORY, f"{name}.{word}{end}")):
                    os.remove(os.path.join(MEMORY, f"{name}.{word}{end}"))
            if full:
                print("more to do", flush=True)
                return
        open(os.path.join(pending, name + ".done"), "w").close()
    print("all done", flush=True)


def truth_of(name, word, rows=()):
    """The careful run's rows. A circuit with a memory nobody has written has one from either state (`<name>.<word>.other.json`, started by
    nodesets at the core's operating point, once `currents_at.py` found both in balance): the one that `rows` is nearer to."""
    paths = [os.path.join(ROOT, "fine", f"{name}.{word}{more}.json") for more in ("", ".other")]
    runs = [json.load(open(path)) for path in paths if os.path.exists(path)]
    truths = [run["rows"] for run in runs if run.get("whole", True)]  # one that stopped short judges nobody
    return min(truths, key=lambda truth: (apart(word, rows, truth) or [0, math.inf])[1], default=[])


def least(side, tags=None):
    """(tag, record) of the fastest whole run among `tags`, or None."""
    ran = [(tag, r) for tag, r in side.items() if (tags is None or tag in tags) and r["seconds"] and r.get("whole", True)]
    return min(ran, key=lambda pair: pair[1]["seconds"], default=None)


NAMED = {"budget": "replay", "held_factor": "held", "independent_sets": "thin", "nested_dissection": "dissected", "torn_krylov": "torn"}


def paths(r):
    """What ran, from the driver's own report: the models, then the methods, `exact` where none but the reference path did."""
    plan = {line.split()[0]: line.split()[1] for line in r.get("plan") or []}
    if not plan:
        return ""
    ran = [NAMED.get(plan[k], plan[k]) for k in ("integrator", "bypass", "linear", "ordering") if plan.get(k) not in (None, "none", "trapezoid_gear2", "sparse_lu", "minimum_degree")]
    rungs = {line.split()[0] for line in r.get("continuation") or []} - {"null", "plain"}
    models = " + ".join(f"{e['instances']} {e['model']}{'' if e['path'] == 'kernel' else ' (' + e['path'] + ')'}" for e in r.get("evaluations") or [])
    return f"{', '.join(ran) or 'exact'}{'; by ' + ', '.join(sorted(rungs)) if rungs else ''}; {models}"


def wrong(one, other):
    """Whether an answer is wrong beside another's, both as `apart` has them: over 0.5% off and over twice as far."""
    return bool(one) and one[1] > 5e-3 and one[1] > 2 * (other[1] if other else 0)


def verdict(r, one, mine, theirs, ours_, swing=None, their_swing=None):
    """The row in a word. `complete` counts for nothing here: an answer over 0.5% off and over twice as far as ngspice's is wrong, and one
    whose swing is off by more than a tenth, however far ngspice's is: an error that is large on both sides hides a circuit that stands still. Where ngspice's own swing is off by as much the word is `both wrong`: a hard deck. By the same measure ngspice is wrong where we are not."""
    first = r["core"]["1"]["status"]
    if first.startswith("no way in"):
        return "refused"
    if not mine:
        return "stops" if one else "both stop"
    if swing and swing > 0.1:
        return "both wrong" if their_swing and their_swing > 0.1 else "wrong"
    if wrong(ours_, theirs):
        return "wrong"
    if one and (their_swing and their_swing > 0.1 or wrong(theirs, ours_)):
        return "ngspice wrong"  # and no gain, whatever the times
    return "slower" if one and one[1]["seconds"] < mine["seconds"] else ""


def table():
    """research/coverage/table.tsv from $COVERAGE/results: a row an analysis, seconds and errors to three digits. An error is the
    root mean square distance from a careful ngspice run over the node's own swing there, the worst watched node's. Of a circuit that swings by
    itself (`drive=autonomous`) it says when it started, no more: there the period's stands in its place. `swing` is a transient's (`moves`)."""
    show = lambda v, digits=3: "" if v is None else f"{v:.{digits}g}"
    out = ["circuit\tanalysis\tset\theld out\ttransistors\tunknowns\tngspice 1\tby\tngspice 2\tby\tngspice 4\tby\tcore 1\tcore 2\tcore 4\tgain 1\tgain 2\tgain 4\tngspice steps\tcore steps\tngspice error\tcore error\tngspice period\tcore period\tngspice swing\tcore swing\tverdict\tran\tsaid\tstood in\tbypass 1\tbypass 4\tbypass error\tcore at"]
    ends = collections.Counter()
    for c in CIRCUITS:
        for path in sorted(glob.glob(os.path.join(RESULTS, c["name"] + ".*.json"))):
            r, word = json.load(open(path)), os.path.basename(path).split(".")[1]
            waves = json.load(gzip.open(path[:-4] + "waves.gz", "rt"))
            sides = [(rows, truth_of(c["name"], word, rows)) for rows in (waves["ngspice"].get("Sparse") or waves["ngspice"].get("KLU"), waves["core"].get("1", []))]
            skipping = apart(word, waves["ngspice"].get(SKIPS, []), sides[0][1])
            right = {tag: way for tag, way in r["ngspice"].items() if not tag.startswith(SKIPS) or not wrong(skipping, apart(word, *sides[0]))}
            one, two, four = (least({tag: way for tag, way in right.items() if int(tag.partition(", ")[2] or 1) <= n}) for n in (1, 2, 4))
            core = {k: v for k, v in r["core"].items() if v["status"] == "complete"}
            mine, pair, wide = core.get("1"), least(core, ("1", "2")), least(core)
            first = r["core"]["1"]
            said = [] if mine else ["core: " + first["status"]]
            said += [] if one else ["ngspice: " + (next((v["said"] for v in r["ngspice"].values() if v["said"]), "") or "stops")]
            gain = lambda theirs, ours: show(theirs[1]["seconds"] / ours["seconds"]) if theirs and ours else ""
            error = lambda e: show(e[1], 2) if e else ""
            theirs, ours_ = (apart(word, *side) for side in sides)
            (their_swing, their_period), (swing, length) = (moves(*side) if word == "tran" else (None, None) for side in sides)
            if length is not None and "drive=autonomous" in c["is"]:
                theirs, ours_ = [their_period] * 2 if their_period is not None else None, [length] * 2
            else:
                their_period = length = None
            word_ = verdict(r, one, mine, theirs, ours_, swing, their_swing)
            ends[word_] += 1
            out.append("\t".join(map(str, (c["name"], word, c["set"], c["held out"], r["transistors"], first.get("unknowns") or "", show(one and one[1]["seconds"]), one[0] if one else "", show(two and two[1]["seconds"]), two[0] if two else "", show(four and four[1]["seconds"]),
                       four[0] if four else "", show(mine and mine["seconds"]), show(pair and pair[1]["seconds"]), show(wide and wide[1]["seconds"]), gain(one, mine), gain(two, pair and pair[1]), gain(four, wide and wide[1]), one[1]["steps"][0] or "" if one else "", (first.get("steps") or {}).get("accepted") or "",
                       *(('', '') if length is not None else (error(theirs), error(ours_))), show(their_period, 2), show(length, 2), show(their_swing, 2), show(swing, 2), word_, paths(first), "; ".join(said), "; ".join(r["stood in"]), *(show((r["ngspice"].get(tag) or {}).get("seconds")) for tag in (SKIPS, SKIPS + ", 4")), error(skipping), r.get("commit", "becf724b")))))
    out.append(f"# wrong and called complete: {ends['wrong']}; wrong on both sides: {ends['both wrong']}; ngspice alone wrong: {ends['ngspice wrong']}; stops where ngspice finishes: {ends['stops']}; refused: {ends['refused']}; slower on one core: {ends['slower']}; both stop: {ends['both stop']}; rows: {sum(ends.values())}")
    print(out[-1])
    engines = collections.Counter(line.split("\t")[-1] for line in out[1:-1])
    out.insert(0, f"# The engine of each row is in its last column: {', '.join(f'{n} rows at {at}' for at, n in engines.most_common())}. A first run of each side, the middle of three processes.")
    with open(os.path.join(HERE, "table.tsv"), "w") as file:
        file.write("\n".join(out) + "\n")


KINDS = (("BSIM4", "bsim4"), ("PSP", "mos_new"), ("bipolar", "bipolar"), ("old MOS and JFET", "mos_old jfet"), ("other transistors", "finfet soi gan power_mos"), ("diodes", "diode"))


def summary():
    """By kind, the first device of KINDS a circuit has: the median gain over the rows that both programs finish and neither has wrong."""
    kind = {c["name"]: next((what for what, tags in KINDS if any("device=" + tag in c["is"].split() for tag in tags.split())), "linear and switches") for c in CIRCUITS}
    tables = []
    for path in sys.argv[2:] or [os.path.join(HERE, "table.tsv")]:
        lines = [line.rstrip("\n").split("\t") for line in open(path) if not line.startswith("#")]
        tables.append({tuple(line[:2]): dict(zip(lines[0], line)) for line in lines[1:]})
    shared = set.intersection(*map(set, tables))
    for path, rows in zip(sys.argv[2:] or ["table.tsv"], tables):
        print(f"{path}: {len(shared)} rows\nkind\trows\tcounted\tgain 1\tlost 1\tgain 4\tlost 4\tours wrong\tboth wrong\tngspice wrong\tonly ours ends\tonly ngspice ends\tneither ends")
        for what in dict.fromkeys([*(what for what, _ in KINDS), "linear and switches", "all"]):
            of = [rows[key] for key in shared if what in (kind[key[0]], "all")]
            number = lambda row, name: float(row.get(name) or 0)
            ends = collections.Counter()
            for row in of:
                a, b, s, t = (max(number(row, side + " " + more) for more in names) for side, names in (("ngspice", ("error", "period")), ("core", ("error", "period")), ("ngspice", ("swing",)), ("core", ("swing",))))
                s, t = (1, 1) if row["verdict"] == "both wrong" else (s, t)  # the table has two digits
                ours, theirs = t > 0.1 or b > 5e-3 and b > 2 * a, s > 0.1 or a > 5e-3 and a > 2 * b
                row["end"] = "neither ends" if not row["core 1"] and not row["ngspice 1"] else "only ngspice ends" if not row["core 1"] else "ours wrong" if ours and not theirs else "only ours ends" if not row["ngspice 1"] else "both wrong" if ours else "ngspice wrong" if theirs else "counted"
                ends[row["end"]] += 1
            gains = {n: [number(row, f"gain {n}") for row in of if row["end"] == "counted"] for n in (1, 4)}
            middle = lambda v: f"{statistics.median(v):.2f}" if v else ""
            print("\t".join(map(str, (what, len(of), ends["counted"], middle(gains[1]), sum(g < 1 for g in gains[1]), middle(gains[4]), sum(g < 1 for g in gains[4]), ends["ours wrong"], ends["both wrong"], ends["ngspice wrong"], ends["only ours ends"], ends["only ngspice ends"], ends["neither ends"]))))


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
    {"tags": tags, "decks": write, "reader": reader, "working": working, "fine": fine, "other": other, "time": timed, "table": table, "summary": summary, "judge": judge}[sys.argv[1]]()
