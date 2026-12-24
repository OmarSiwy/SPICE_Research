#!/usr/bin/env python3
"""Who starts, finishes and is right on the open circuits of the coverage set (branch `coverage`, research/coverage; its holdout is left out): our core, ngspice 47,
Xyce and VACASK, one run each, one core, no time taken for a result.
Usage: python3 -I research/rivals/robust.py <coverage worktree> <our vs-driver> <Xyce> <VACASK> [<name>.<analysis>...]
Transients, operating points and sweeps. Each program gets ngspice's own longest step. Xyce reads the deck the coverage branch writes for ngspice, its analysis and output line written its way;
VACASK gets the same elements in its words from here (its own `ng2vc` knows no source and fails on these decks). A line: the circuit, then per program `ok` with the worst node's largest and rms distance from the careful run over
its swing (run.py's `apart`), or why not: `refused` (it does not read the deck: a feature or our conversion, not robustness), `stopped`, `wrong end` or `over <seconds>`."""
import os
import re
import subprocess
import sys
import tempfile

import numpy as np

coverage, driver, xyce, vacask, *wanted = sys.argv[1:]
os.environ.setdefault("DRIVER", driver)
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(coverage, "research", "coverage"))
import run  # noqa: E402

LIMIT, LARGEST = 60, 4_000_000


def raw(path, names, form):
    head, body = open(path, "rb").read().split(b"Binary:\n", 1)
    text = head.decode()
    columns, points = (int(re.search(word + r": *(\d+)", text)[1]) for word in ("No. Variables", "No. Points"))
    order = [line.split()[1].lower() for line in text.split("\nVariables:", 1)[1].strip().splitlines()[:columns]]
    table = np.frombuffer(body, np.float64, columns * points).reshape(points, columns)
    places = [order.index(form.format(n.lower())) for n in names]
    return [[row[0], *(row[k] for k in places)] for row in table.tolist()]


def process(words, work, environment=None):
    try:
        done = subprocess.run(words, capture_output=True, text=True, errors="replace", timeout=LIMIT, cwd=work, env=os.environ | (environment or {}), check=False)
    except subprocess.TimeoutExpired:
        return None, f"over {LIMIT} s"
    return done.returncode, done.stdout + done.stderr


def split(text):
    """The elements of ngspice's deck, and the words of its analysis."""
    lines = [line for line in text.splitlines() if not line.startswith(".options acct")]
    at = lines.index(".control")
    asked = next(line.split() for line in lines[at:] if line.split()[0] in ("tran", "op", "dc"))
    return lines[:at], asked


def of_xyce(d, text, work):
    lines, asked = split(text)
    if asked[0] == "tran":
        uic = " uic" if "uic" in asked else ""
        lines += [f".tran {asked[1]} {asked[2]} 0 {run.cap_of(d)!r}{uic}"]
    else:
        lines += ["." + " ".join(asked)]
    kind = "tran" if asked[0] == "tran" else "dc"
    if asked[0] == "op":
        lines[-1] = ".op"
    lines += [".options linsol klu_repivot=0", f".print {kind} format=raw file=x.raw " + " ".join(f"v({n})" for n in d.watch), ".end"]
    open(os.path.join(work, "deck.cir"), "w").write("\n".join(lines) + "\n")
    code, log = process([xyce, "deck.cir"], work)
    if code is None:
        return log, []
    out = os.path.join(work, "x.raw")
    if code or not os.path.exists(out):
        began = "Percent complete" in log or "DC Operating Point" in log or "Time step too small" in log or "time step too small" in log.lower() or "failed to converge" in log.lower()
        said = next((line.strip() for line in log.splitlines() if re.search(r"error|abort|too small", line, re.I) and "Residual" not in line), "")
        return ("stopped: " if began else "refused: ") + said[:110], []
    return "ok", raw(out, d.watch, "v({})")


SHAPES = {"pulse": ("pulse", ("val0", "val1", "delay", "rise", "fall", "width", "period")), "sin": ("sine", ("sinedc", "ampl", "freq", "delay", "theta")),
          "exp": ("exp", ("val0", "val1", "delay", "tau1", "td2", "tau2"))}


def source(line):
    """An independent or linear controlled source in VACASK's words: None for any other element."""
    w = line.replace("(", " ( ").replace(")", " ) ").lower().split()
    kind = {"v": "vsource", "i": "isource", "e": "vcvs", "g": "vccs"}.get(w[0][0]) if w and w[0][0].isalpha() else None
    if kind in ("vcvs", "vccs"):
        return f"{w[0]} ({' '.join(w[1:5])}) {kind} gain={float(w[5])!r}"
    if not kind:
        return None
    shape = next((k for k in w[3:] if k in SHAPES or k == "pwl"), None)
    if shape is None:
        return f"{w[0]} ({w[1]} {w[2]}) {kind} dc={w[w.index('dc') + 1] if 'dc' in w else w[3]}"
    values = w[w.index("(", w.index(shape)) + 1:w.index(")", w.index(shape))]
    if shape == "pwl":
        return f'{w[0]} ({w[1]} {w[2]}) {kind} type="pwl" wave=[{", ".join(values)}]'
    name, words = SHAPES[shape]
    pairs = dict(zip(words, values))
    if shape == "exp":  # ngspice names the start of the fall, VACASK how long the rise lasts
        pairs["td2"] = repr(float(pairs["td2"]) - float(pairs["delay"]))
    return f'{w[0]} ({w[1]} {w[2]}) {kind} type="{name}" ' + " ".join(f"{k}={v}" for k, v in pairs.items())


MODULES = {("mos", "1"): "mos1", ("mos", "2"): "mos2", ("mos", "3"): "mos3", ("mos", "14"): "bsim4v8", ("mos", "54"): "bsim4v8", ("mos", "8"): "bsim3v3", ("bjt", "1"): "bjt", ("d", "1"): "diode", ("jf", "1"): "jfet1", ("vdmos", "1"): "vdmos"}
CARDS = {"nmos": ("mos", 1), "pmos": ("mos", -1), "npn": ("bjt", 1), "pnp": ("bjt", -1), "d": ("d", None), "njf": ("jf", 1), "pjf": ("jf", -1), "vdmos": ("vdmos", 1)}
TERMINALS = {"m": 4, "q": 4, "d": 2, "j": 3, "r": 2, "c": 2, "l": 2}


def card(line):
    """A model line in VACASK's words, and the library it needs."""
    w = line.replace("(", " ").replace(")", " ").lower().split()
    family, sign = CARDS[w[2]]
    if family == "vdmos":
        sign = -1 if "pchan" in w else 1
    pairs = dict(p.split("=") for p in w[3:] if "=" in p)
    module = MODULES[family, pairs.pop("level", "1")]
    pairs.pop("version", None)
    return f"model {w[1]} sp_{module} " + (f"type={sign} " if sign else "") + " ".join(f"{k}={v}" for k, v in pairs.items()), module


def of_vacask(d, text, work):
    lines, asked = split(text)
    begun, body, modules, vertical = re.findall(r"^\.ic\s+v\((\S+?)\)\s*=\s*(\S+)", "\n".join(lines), re.M | re.I), [], {"resistor", "capacitor", "inductor"}, set()
    for line in lines[1:]:
        w = line.lower().split()
        if not w or w[0].startswith((".ic", ".nodeset", "*")):
            continue
        made = source(line) if asked[0] != "dc" or w[0] != asked[1].lower() else f"{w[0]} ({w[1]} {w[2]}) vsource dc=0"
        if w[0] == ".model":
            try:
                made, module = card(line)
            except KeyError as error:
                return f"refused: no model for {error}", []
            modules.add(module)
            vertical |= {w[1]} if module == "vdmos" else set()
        elif not made and w[0][0] in TERMINALS:
            count = 3 if set(w) & vertical else TERMINALS[w[0][0]]
            rest = w[1 + count:]
            made = f"{w[0]} ({' '.join(w[1:1 + count])}) " + (f"{w[0][0]} {w[0][0]}={rest[0]}" if w[0][0] in "rcl" else " ".join(rest))
        if not made:
            return f"refused: no way to write {line[:60]}", []
        body.append(made)
    head = [d.title if hasattr(d, "title") else "circuit"] + [f'load "spice/{m}.osdi"' for m in sorted(modules)] + [f"model {k} {k}" for k in ("vsource", "isource", "vcvs", "vccs")]
    body = "\n".join(head + ["model r sp_resistor", "model c sp_capacitor", "model l sp_inductor"] + body)
    if asked[0] == "tran":
        ic = " ic={" + ", ".join(f'"{n}", {v}' for n, v in begun) + "}" if begun else ""
        ask = f"analysis t tran step={asked[1]} stop={asked[2]} maxstep={run.cap_of(d)!r}" + (' icmode="uic"' if "uic" in asked else "") + ic
    elif asked[0] == "op":
        ask = "analysis t op"
    else:
        ask = f'sweep s instance="{asked[1]}" parameter="dc" from={asked[2]} to={asked[3]} step={asked[4]}\n  analysis t op'
    open(os.path.join(work, "deck.sim"), "w").write(body + "\n\ncontrol\n  options strictforce=0\n  save " + " ".join(f"v({n})" for n in d.watch) + f"\n  {ask}\nendc\n")
    code, log = process([vacask, "-sp", "deck.sim"], work)
    if code is None:
        return log, []
    out = os.path.join(work, "t.raw")
    if code or not os.path.exists(out):
        began = "Running analysis" in log
        said = next((line.strip() for line in log.splitlines() if re.search(r"error|fail|unknown|not found|abort", line, re.I)), (log.strip().splitlines() or [""])[-1])
        return ("stopped: " if began else "refused: ") + said[:110], []
    return "ok", raw(out, d.watch, "{}")


def of_ngspice(d, text, work):
    spent, rows, log = run.ngspice(d, os.path.join(work, "ng"), seconds=LIMIT)
    return ("ok" if spent and rows else log if log.startswith("stopped after") else "stopped: " + log.strip().splitlines()[-1][:100]), rows


def of_core(d, text, work):
    try:
        out = run.core(d.core_text(), os.path.join(work, "core"), 1, 1)
    except run.deck.Unsupported as error:
        return f"refused: {error}"[:120], []
    return ("ok" if out["status"] == "complete" else out["status"][:120]), run.rows_of_core(d, out)


for row in run.CIRCUITS:
    if row["held out"]:
        continue
    for word, d in run.decks(row["name"]) or ():
        name = f"{row['name']}.{word}"
        if d.analysis[0] not in ("tran", "op", "dc") or (wanted and name not in wanted):
            continue
        with tempfile.TemporaryDirectory(dir="/dev/shm") as work:
            try:
                text = d.ngspice_text(os.path.join(work, "n.data"), osdi=[])
            except run.deck.Unsupported:  # no twin in ngspice's words, so none for the others
                continue
            if len(text) > LARGEST:
                continue
            truth, said = run.truth_of(row["name"], word), []
            for who, how in (("core", of_core), ("ngspice", of_ngspice), ("Xyce", of_xyce), ("VACASK", of_vacask)):
                try:
                    state, rows = how(d, text, work)
                except (ValueError, KeyError, IndexError) as error:
                    state, rows = f"refused: its output does not hold what was asked ({error})"[:110], []
                if state == "ok" and d.analysis[0] == "op":
                    rows = [[0.0] + r[-len(d.watch):] for r in rows]
                if state == "ok" and not run.whole(d, rows):
                    state = "wrong end"
                off = run.apart(d, rows, [[0.0] + r[-len(d.watch):] for r in truth] if d.analysis[0] == "op" else truth) if state == "ok" else None
                said.append(f"{who} {state}" + (f" {off[0]:.2g} {off[1]:.2g}" if off else ""))
        print(f"{name}\t" + "\t".join(said), flush=True)
