#!/usr/bin/env python3
"""Every analysis card once on two circuits whose supply mesh the planner tears out: 1,200 BSIM4 transistors on a mesh of 16 by 16, and an SRAM of 32 rows by 64
columns. Two programs side by side.

Usage: python3 -I everycard.py <circuit-spice before> <circuit-spice after> [<ngspice>]
One line a card and circuit: how each program ended, and whether what they wrote is the same bytes. `no body` is the planner's choice refused by the run, `signal`
a crash; "over 120 s" is an answer. With an ngspice the `.ac` of the amplifiers is held against it at three frequencies, over the largest volts of each.
Ends with the number of cards that the second program ends by `no body`, by a signal, or, for `.op`, `.dc` and `.tran`, with other bytes than the first.
Why it is here: until `small-signal-solver` twelve kinds of card did not run on either circuit, and nobody had tried one on a mesh that is torn. `everycard.txt` is
its table of 26 December 2026, 9b6979a9 against 4ea264fb. The SRAM starts cold there, so its cells stand balanced between their two states, and `.pz` finds no pole."""
import concurrent.futures
import os
import random
import re
import subprocess
import sys
import tempfile

LIMIT = 120
MOS = ".model nch nmos level=54 toxe=1.8e-9 toxp=1.5e-9 toxm=1.8e-9 vth0=0.3 k1=0.5 k2=-0.1 vsat=1.5e5 u0=300 rdsw=200 nfactor=1.5 voff=-0.1 cdsc=0 cdscd=0"


def amplifiers(count=300, side=16, seed=1):
    """Two gain stages with degeneration and a follower each, hung on a supply mesh with ammeters in it."""
    chance = random.Random(seed)
    lines = [MOS, "vdd vdd 0 1.2", "{input}", "vb vb 0 0.6", "rfeed vdd m0_0 0.05"]
    for i in range(side):
        for j in range(side):
            if i + 1 < side:
                lines.append(f"rv{i}_{j} m{i}_{j} m{i + 1}_{j} {0.5 + chance.random():.4f}")
            if j + 1 < side:
                metered = chance.random() < 0.1
                if metered:
                    lines.append(f"va{i}_{j} m{i}_{j} am{i}_{j} 0")
                lines.append(f"rh{i}_{j} {'am' if metered else 'm'}{i}_{j} m{i}_{j + 1} {0.5 + chance.random():.4f}")
    for k in range(count):
        supply = f"m{chance.randrange(side)}_{chance.randrange(side)}"
        gate = "in" if k == 0 else f"o{chance.randrange(k)}" if chance.random() < 0.3 else "in"
        lines += [f"ma{k} a{k} {gate} sa{k} 0 nch w=2u l=0.1u", f"rsa{k} sa{k} 0 {800 + 400 * chance.random():.2f}", f"rla{k} {supply} a{k} {2500 + 500 * chance.random():.2f}",
                  f"mb{k} {supply} a{k} b{k} 0 nch w=4u l=0.1u", f"mc{k} b{k} vb 0 0 nch w=1u l=0.1u",
                  f"md{k} o{k} b{k} sd{k} 0 nch w=2u l=0.1u", f"rsd{k} sd{k} 0 {800 + 400 * chance.random():.2f}", f"rlo{k} {supply} o{k} {2500 + 500 * chance.random():.2f}"]
    return "\n".join(lines) + "\n"


def sram(rows=32, columns=64):
    """`src/bench/circuits/sram.zig` as a deck, by a level 1 card; its loads are written as currents, for a resistor would join each cell to the mesh."""
    lines = [".model n nmos level=1 vto=0.5 kp=1m", "vdd p0_0 0 1.8", "{input}"]
    for r in range(rows):
        for c in range(columns):
            if c + 1 < columns:
                lines.append(f"rx{r}_{c} p{r}_{c} p{r}_{c + 1} 0.5")
            if r + 1 < rows:
                lines.append(f"ry{r}_{c} p{r}_{c} p{r + 1}_{c} 0.5")
            lines.append(f"cp{r}_{c} p{r}_{c} 0 20f")
            lines += [f"rw{r}_{c} {'in' if c == 0 else f'w{r}_{c - 1}'} w{r}_{c} 50", f"cw{r}_{c} w{r}_{c} 0 2f"]
            for line in ("bl", "bb"):
                lines.append(f"c{line}{r}_{c} {line}{c}_{r} 0 2f")
                lines.append(f"b{line}{c} p0_0 {line}{c}_0 i='v(p0_0,{line}{c}_0)/5k'" if r == 0 else f"r{line}{r}_{c} {line}{c}_{r - 1} {line}{c}_{r} 50")
            lines.append(f"cc{r}_{c} bl{c}_{r} bb{c}_{r} 1f")
            wide, narrow = (1.05, 0.95) if (r + c) % 2 == 0 else (0.95, 1.05)
            for own, other, width, line in (("q", "qb", wide, "bl"), ("qb", "q", narrow, "bb")):
                lines += [f"bl{own}{r}_{c} p{r}_{c} {own}{r}_{c} i='v(p{r}_{c},{own}{r}_{c})/20k'", f"m{own}{r}_{c} {own}{r}_{c} {other}{r}_{c} 0 0 n w={width}u l=1u",
                          f"c{own}{r}_{c} {own}{r}_{c} 0 10f", f"ma{own}{r}_{c} {line}{c}_{r} w{r}_{c} {own}{r}_{c} 0 n w=1u l=1u"]
    return "\n".join(lines) + "\n"


# Name, deck, the output, the input's DC level.
CIRCUITS = [("1,200 BSIM4 on 16 by 16", amplifiers(), "o58", 0.55), ("SRAM of 32 by 64", sram(), "q3_5", 0)]


def cards(output, level):
    still, moving, port = f"vin in 0 {level} ac 1", f"vin in 0 sin({level} 10m 100meg) ac 1", f"vin in 0 dc {level} ac 1 portnum 1 z0 50"
    return [
        (".op", still, ".op"), (".dc", still, f".dc vin {level} {level + 0.02:g} 0.01"), (".tran", moving, ".tran 100p 5n"), (".ac", still, ".ac dec 1 1k 100meg"),
        (".noise", still, f".noise v({output}) vin lin 1 1k 1k"), (".tf", still, f".tf v({output}) vin"), (".sens", still, f".sens v({output})"),
        (".pz", still, f".pz in 0 {output} 0 vol pz"), (".sp", port, ".sp lin 1 1meg 1meg"), (".disto", still, ".disto dec 1 1k 10k"), (".trannoise", moving, f".tran 100p 5n\n.trannoise v({output}) points=2"),
        (".pss", moving, ".pss 100meg 32"), (".hb", moving, ".hb 100meg 4"), (".pac", moving, ".pac 100meg lin 1 1k 1k 1"), (".pnoise", moving, f".pnoise v({output}) vin lin 1 1k 1k 100meg"),
        (".hbac", moving, ".hb 100meg 4\n.hbac lin 1 1k 1k"), (".hbnoise", moving, f".hb 100meg 4\n.hbnoise v({output}) vin lin 1 1k 1k"),
        ("four in one", still, f".op\n.ac lin 1 1k 1k\n.noise v({output}) vin lin 1 1k 1k\n.tf v({output}) vin"),
    ]


def ended(program, deck):
    """How a run ended, in a word or two, and what it wrote."""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        with open(f"{folder}/d.cir", "w") as file:
            file.write(deck)
        try:
            told = subprocess.run([program, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw", "threads=2"], capture_output=True, text=True, timeout=LIMIT)
        except subprocess.TimeoutExpired:
            return f"over {LIMIT} s", b""
        said = told.stdout + told.stderr
        wrote = open(f"{folder}/o.raw", "rb").read() if os.path.exists(f"{folder}/o.raw") else b""
    if told.returncode < 0:
        return f"signal {-told.returncode}", wrote
    if "no body for that" in said:
        return "no body", wrote
    refused = re.findall(r"refused: (.{0,70})", said)
    if refused:
        return "refused: " + refused[0], wrote
    if "NOT COMPLETE" in said:
        return re.findall(r"NOT COMPLETE \(\w+\)", said)[0], wrote
    return ("runs" if told.returncode == 0 and wrote else f"exit {told.returncode} without a word"), wrote


def against_ngspice(program, ngspice):
    """`.ac` of the amplifiers at 1 kHz, 1 MHz and 1 GHz: the furthest node of ours from ngspice's, over the largest of the frequency."""
    import numpy

    sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "frontend"))
    from corpus import plots_of

    deck = "amplifiers\n" + CIRCUITS[0][1].replace("{input}", "vin in 0 0.55 ac 1")
    tables = []
    for name, tight in (("ours", ".options reltol=1e-6\n"), ("ngspice", ".options reltol=1e-6\n")):
        with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
            with open(f"{folder}/d.cir", "w") as file:
                file.write(f"{deck}{tight}.ac dec 1 1k 1g\n.end\n")
            command = [program, f"{folder}/d.cir", f"out={folder}/o.raw", "format=raw"] if name == "ours" else [ngspice, "-b", "-r", f"{folder}/o.raw", f"{folder}/d.cir"]
            subprocess.run(command, capture_output=True, timeout=600)
            _, columns, rows = next(plot for plot in plots_of(open(f"{folder}/o.raw", "rb").read()) if plot[0].startswith("AC"))
            tables.append({column.lower(): numpy.array([rows.at(row, at) for row in range(len(rows))]) for at, column in enumerate(columns)})
    ours, theirs = tables
    nodes = sorted(column for column in ours if column.startswith("v(") and column in theirs)
    for hertz in (1e3, 1e6, 1e9):
        row, other = (int(numpy.argmin(abs(table["frequency"].real - hertz))) for table in tables)
        assert abs(ours["frequency"][row].real / hertz - 1) < 1e-6 and abs(theirs["frequency"][other].real / hertz - 1) < 1e-6
        largest = max(abs(theirs[node][other]) for node in nodes)
        off, node = max((abs(ours[node][row] - theirs[node][other]) / largest, node) for node in nodes)
        print(f".ac at {hertz:g} Hz against ngspice: {len(nodes)} nodes, furthest {off:.1e} of the largest at {node}; v(o58) {abs(ours['v(o58)'][row]):.6g} for {abs(theirs['v(o58)'][other]):.6g}")


if __name__ == "__main__":
    asked = [(name, card, f"{name}\n{deck.replace('{input}', source)}{text}\n.end\n") for name, deck, output, level in CIRCUITS for card, source, text in cards(output, level)]
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        both = list(pool.map(lambda job: [ended(program, job[2]) for program in sys.argv[1:3]], asked))
    broken = 0
    for (name, card, _), ((before, wrote), (after, writes)) in zip(asked, both):
        same = "the same bytes" if wrote == writes and wrote else "nothing written" if not wrote and not writes else "other bytes"
        bad = after == "no body" or after.startswith("signal") or "without a word" in after or card in (".op", ".dc", ".tran") and same != "the same bytes"
        broken += bad
        print(f"{name:24} {card:12} before: {before:32} after: {after:32} {same}{'  BROKEN' if bad else ''}")
    if len(sys.argv) > 3:
        against_ngspice(sys.argv[2], sys.argv[3])
    sys.exit(broken)
