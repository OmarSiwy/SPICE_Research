#!/usr/bin/env python3
"""The runs of README.md: every arm of every circuit at the same moved tolerances, one JSON line a run.

    python3 arms.py nodes                          decks and fine references of the circuits with nodes of their own (`n_...`)
    python3 arms.py errors <out.jsonl> [name ...]  the runs; circuits already in <out.jsonl> are passed over. $ARMS=C,D runs those alone
    python3 arms.py care <out.jsonl> [name ...]    arm A once with eight times the care, for the judge's test of the references
    python3 arms.py admits [name ...]              which arm runs at all, without an error read or printed

$TESTBED_DATA holds the testbed's cases, $COVERAGE the coverage decks and references, $DRIVER the core, $NGSPICE ngspice 47.
"""
import csv
import functools
import json
import multiprocessing
import os
import re
import subprocess
import sys
import tempfile
import time

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.dont_write_bytecode = True
sys.path[:0] = [os.path.join(HERE, "..", *folder) for folder in (("vs-ngspice",), ("testbed",), ("campaign", "third"), ("campaign", "matrix"))]
import new  # noqa: E402  (patches cases.describe with `w_`; it brings own.py, `u_`)
import unseen2  # noqa: E402,F401  (`v_`)
import tank  # noqa: E402
import fastest  # noqa: E402

cases, compare = new.cases, new.compare
COVERAGE, DRIVER, NGSPICE = os.environ["COVERAGE"], os.environ["DRIVER"], os.environ["NGSPICE"]
TABLE = list(csv.DictReader(open(os.path.join(HERE, "circuits.tsv")), delimiter="\t"))
DEFAULTS = {"reltol": 1e-3, "vntol": 1e-6, "abstol": 1e-12, "chgtol": 1e-14}
A = ("bypass=none", "published=linearised", "linear=sparse_lu")
ARMS = {"A": A, "B": ("bypass=none", "published=updated", "linear=sparse_lu"), "C": ("bypass=budget", "published=updated", "linear=sparse_lu"),
        "D": ("bypass=budget", "published=updated", "linear=held_factor"), "default": (), "care": A}
PAIRS, JOBS, SLOW, LIMIT, CARE = 60, 12, 5.0, int(os.environ.get("LIMIT", 300)), 8    # a machine that halts its jobs for a timing asks for more
SCALES = [.999 + .002 * k / (PAIRS - 1) for k in range(PAIRS)]


def resistive(d):
    """`d` with drain and source resistances in nodes of their own: `rdsmod=1` on both cards, in both simulators' decks."""
    def with_nodes(render):
        def rendered(*given, **named):
            plain = compare.card
            def card(name):
                line, parameters = plain(name)
                return line.rstrip().rstrip(")") + " rdsmod=1" + (")" if line.rstrip().endswith(")") else ""), [*parameters, ("rdsmod", 1.0)]
            compare.card = card
            try:
                return render(*given, **named)
            finally:
                compare.card = plain
        return rendered
    d.core_text, d.ngspice_deck = with_nodes(d.core_text), with_nodes(d.ngspice_deck)
    return d


def careful(core):
    """The deck with its longest step at ngspice's own over the root of `CARE`."""
    tran = re.search(r"^tran .*$", core, re.M)[0]
    word, step, end, *own = tran.split()
    longest = float(own[0]) if own else min(float(step), float(end) / 50)
    return core.replace(tran, f"{word} {step} {end} {longest / CARE ** .5!r}", 1)


shared = cases.describe
cases.describe = lambda name: resistive(cases.describe(name[2:])) if name.startswith("n_") else tank.resonator(new) if name == "t_tank" else shared(name)


@functools.lru_cache(1)
def coverage_reference(name):
    kept = os.path.join(cases.DATA, name + ".reference.npy")
    if not os.path.exists(kept):
        rows = json.load(open(os.path.join(COVERAGE, "fine", name + ".tran.json")))["rows"]
        np.save(kept, np.array(rows))
    return np.load(kept)


def between(t, x, at):
    """`x` of `t` read at `at`: the cubic through four points where their distances are alike, else the line."""
    k = np.clip(np.searchsorted(t, at) - 1, 0, len(t) - 2)
    u = (at - t[k]) / (t[k + 1] - t[k])
    out = x[k] + u[:, None] * (x[k + 1] - x[k])
    inside = (k > 0) & (k < len(t) - 2)
    j = k[inside]
    h = np.stack([t[j] - t[j - 1], t[j + 1] - t[j], t[j + 2] - t[j + 1]])
    alike = h.max(0) < 2 * h.min(0)
    where, j = np.flatnonzero(inside)[alike], j[alike]
    p, q = np.stack([t[j + d] for d in (-1, 0, 1, 2)]), 0
    for a in range(4):
        w = np.prod([(at[where] - p[b]) / (p[a] - p[b]) for b in range(4) if b != a], axis=0)
        q = q + w[:, None] * x[j + a - 1]
    if len(where):
        out[where] = q
    return out


class Covered:
    """A coverage circuit by its two decks."""

    def __init__(self, name):
        self.name, folder = name, os.path.join(COVERAGE, "decks", name + ".tran")
        self.core, self.deck = open(folder + ".txt").read(), open(folder + ".cir").read()

    def ngspice(self, work):
        return self.deck, re.search(r"^wrdata (\S+)", self.deck, re.M)[1]

    def errors(self, rows):
        reference, rows = coverage_reference(self.name), np.asarray(rows)
        rows = rows[rows[:, 0] <= reference[-1, 0]]
        away = rows[:, 1:] - between(reference[:, 0], reference[:, 1:], rows[:, 0])
        return [float(np.abs(away).max()), float(np.sqrt((away ** 2).mean()))]


class Known:
    """A testbed case, or a layout from its settled start."""

    def __init__(self, name):
        self.name, self.circuit = name, fastest.Layout(name) if name in fastest.LAYOUTS else fastest.Circuit(name)
        self.core = self.circuit.core

    def ngspice(self, work):
        return fastest.deck_of(self.circuit, os.path.join(work, "out"), "KLU", 0), "out"

    def errors(self, rows):
        return fastest.errors(self.circuit, rows)


@functools.lru_cache(1)
def circuit_of(name):
    return (Covered if next(r for r in TABLE if r["circuit"] == name)["reference"] == "coverage" else Known)(name)


def one(job):
    """One run of one arm: its errors and counts, or why there are none."""
    name, arm, scale = job
    c, row = circuit_of(name), {"circuit": name, "arm": arm, "scale": round(scale, 8)}
    moved = {k: f"{v * scale / (CARE if arm == 'care' else 1):.12g}" for k, v in DEFAULTS.items()}
    with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
        began = time.perf_counter()
        if arm == "47":
            deck, out = c.ngspice(work)
            title, rest = deck.split("\n", 1)
            end, rows = float(re.search(r"^tran \S+ (\S+)", deck, re.M)[1]), None
            for solver in ("klu", ""):                      # its KLU stops on a coil that starts at zero
                began = time.perf_counter()
                open(os.path.join(work, "x.cir"), "w").write(f"{title}\n.options {solver} {' '.join(f'{k}={v}' for k, v in moved.items())}\n{rest}")
                try:
                    done = subprocess.run([NGSPICE, "-b", "x.cir"], cwd=work, capture_output=True, text=True, timeout=LIMIT)
                except subprocess.TimeoutExpired:
                    return {**row, "seconds": LIMIT, "refused": f"over {LIMIT} s"}
                row["seconds"], row["solver"], said = round(time.perf_counter() - began, 3), solver or "sparse", done.stdout + done.stderr
                if os.path.exists(os.path.join(work, out)):
                    rows = np.loadtxt(os.path.join(work, out), skiprows=1, ndmin=2)
                    if len(rows) and rows[-1, 0] > .999 * end:
                        break
                    rows = None
            if rows is None:
                return {**row, "refused": "not to the end: " + said.strip()[-120:]}
            row["counts"] = [int(float(re.search(k + r" =\s*([-+0-9.eE]+)", said)[1])) for k in ("Accepted timepoints", "Rejected timepoints", "Transient iterations")]
        else:
            deck, answers = os.path.join(work, "deck"), os.path.join(work, "answers")
            open(deck, "w").write(careful(c.core) if arm == "care" else c.core)
            done = subprocess.run([DRIVER, deck, answers, "workers=1", "repeats=1", *(f"accuracy.{k}={v}" for k, v in moved.items()), *ARMS[arm]], capture_output=True, text=True, timeout=LIMIT)
            row["seconds"] = round(time.perf_counter() - began, 3)
            if done.returncode or not os.path.exists(answers):
                return {**row, "refused": (done.stderr or str(done.returncode)).split("\n")[0][:120]}
            text = open(answers).read()
            out = compare.parse_core(text)
            if out["status"] != "complete":
                return {**row, "refused": out["status"]}
            row["plan"] = {k: re.search(rf"^{k}\s+(\S+)", text, re.M)[1] for k in ("linear", "bypass")}
            rows, row["counts"] = out["rows"], [out["steps"]["accepted"], out["steps"]["rejected"], sum(out["iterations"])]
        row["worst"], row["rms"] = c.errors(rows)
    return row


def main():
    what, names = sys.argv[1], [r["circuit"] for r in TABLE]
    if what == "nodes":
        cases.RECORD = os.path.join(cases.DATA, "nodes.json")
        compare.NGSPICE = NGSPICE
        with multiprocessing.Pool(7) as pool:
            pool.starmap(cases.make, [(n, False, {}) for n in names if n.startswith("n_")], 1)
        return
    with multiprocessing.Pool(JOBS) as pool:
        if what == "admits":
            jobs = [(n, a, 1.) for n in sys.argv[2:] or names for a in (*ARMS, "47") if a != "care"]
            for r in pool.imap(one, jobs, 1):
                print(f"{r['circuit']:22} {r['arm']:8} {r['seconds']:7.2f} s  {r.get('refused') or r['counts']} {r.get('plan', '')}", flush=True)
            return
        out = sys.argv[2]
        if what == "care":
            with open(out, "a") as file:
                file.write("".join(json.dumps(r) + "\n" for r in pool.imap(one, [(n, "care", 1.) for n in sys.argv[3:] or names], 1)))
            return
        had = {json.loads(line)["circuit"] for line in open(out)} if os.path.exists(out) else set()
        for name in sys.argv[3:] or names:
            if name in had:
                continue
            some = os.environ.get("ARMS")
            first = one((name, "47", 1.)) if not some else None
            arms = some.split(",") if some else [*(a for a in ARMS if a != "care"), *(["47"] if first["seconds"] < SLOW and "refused" not in first else [])]
            rows = pool.map(one, [(name, a, s) for s in SCALES for a in arms], 1)
            with open(out, "a") as file:
                file.write("".join(json.dumps(r) + "\n" for r in [*rows, *([{**first, "arm": "47 once"}] if first else [])]))
            print(name, len(rows), "runs", flush=True)


if __name__ == "__main__":
    main()
