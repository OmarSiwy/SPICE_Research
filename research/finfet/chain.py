#!/usr/bin/env python3
"""Inverter chains of ASAP7's transistors as a deck of ours and one of ngspice's, for ../vs-ngspice/two_decks.py.

    python3 chain.py <stages> <folder> <bsimcmg.osdi> [cut=125]      writes <folder>/asap7_<stages>.txt and .cir

Chains of `cut` stages side by side on one pulse: 125 is what the pulse crosses in the 1 ns, so every transistor switches (`cut=<stages>` is the one
long chain published first, 70 to 94% of it at rest). 0.7 V, gates of 20 nm, 3 fins, 0.5 fF a stage. The cards are the fixture's, less the parameters
BSIM-CMG 112.1 no longer has. The .osdi is openvaf-r's build of models/bsimcmg.va, for ngspice alone; the ngspice needs OSDI (../rivals/build.sh, ngspice47).
"""
import os
import re
import sys

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
SCALE = {"f": 1e-15, "p": 1e-12, "n": 1e-9, "u": 1e-6, "m": 1e-3, "k": 1e3, "g": 1e9, "": 1}
VDD, STOP, PULSE = 0.7, 1e-9, "0 0.7 5e-11 2e-11 2e-11 4e-10 1e-9"

stages, folder, osdi = int(sys.argv[1]), sys.argv[2], sys.argv[3]
cut = next((int(w[4:]) for w in sys.argv[4:] if w.startswith("cut=")), 125)
declared = set(re.findall(r"(?:parameter\s+(?:real|integer)\s+|`(?:mpr|bpr|ipr|mpi|bpi|ipi)\w+\(\s*)(\w+)", open(os.path.join(ROOT, "models", "bsimcmg.va")).read().lower()))
cards, card = {}, None
for line in open(os.path.join(ROOT, "tests", "fixtures", "frontend", "asap7_rvt.pm")):
    line = line.split("$")[0].strip()
    if line.lower().startswith(".model"):
        _, name, kind, line = (line + " ").split(" ", 3)
        card = cards[name] = {"type": 1.0 if kind.lower() == "nmos" else -1.0}
    elif not line.startswith("+"):
        continue
    for k, v, unit in re.findall(r"(\w+)\s*=\s*([-+]?[\d.]+(?:[eE][-+]?\d+)?)([a-zA-Z]*)", line):
        if k.lower() in declared - {"level", "version", "type"}:
            card[k.lower()] = float(v) * SCALE[unit.lower()[:1]]
for card in cards.values():
    card |= {"l": 20e-9, "nfin": 3.0}
pair = [cards["nmos_rvt"], cards["pmos_rvt"]]
before = lambda k: "n0" if (k - 1) % cut == 0 else f"n{k - 1}"
watch = [f"n{k}" for first in range(1, stages + 1, cut) for k in (first, first + cut // 2, min(first + cut, stages + 1) - 1)][:48]
words = lambda card: " ".join(f"{k}={float(v)!r}" for k, v in card.items())
ours = [f"node {n}" for n in ["vdd"] + [f"n{k}" for k in range(stages + 1)]]
ours += [f"card c{i} bsimcmg {stages} geometry  parameters {words(card)}" for i, card in enumerate(pair)] + [f"vdc vdd 0 {VDD}", f"vpulse n0 0 {PULSE}"]
theirs = [f"* {stages} inverters of ASAP7 in chains of {cut}"] + [f".model m{i} bsimcmg_va {words(card)}" for i, card in enumerate(pair)] + [f"vdd vdd 0 {VDD}", f"vin n0 0 pulse({PULSE})"]
for k in range(1, stages + 1):
    ours += [f"x c0 1 n{k} {before(k)} 0 0 0", f"x c1 1 n{k} {before(k)} vdd vdd 0", f"c n{k} 0 5e-16"]
    theirs += [f"nn{k} n{k} {before(k)} 0 0 m0", f"np{k} n{k} {before(k)} vdd vdd m1", f"c{k} n{k} 0 5e-16"]
ours += [f"tran 5e-12 {STOP}", "watch " + " ".join(watch)]
theirs += [".options klu", ".control", f"pre_osdi {os.path.abspath(osdi)}", "set wr_singlescale", "set wr_vecnames", "option numdgt=17", f"tran 5e-12 {STOP} 0 5e-12", "rusage all",
           f"wrdata asap7_{stages}.data " + " ".join(f"v({n})" for n in watch), "quit", ".endc", ".end"]
for suffix, lines in ((".txt", ours), (".cir", theirs)):
    open(os.path.join(folder, f"asap7_{stages}{suffix}"), "w").write("\n".join(lines) + "\n")
