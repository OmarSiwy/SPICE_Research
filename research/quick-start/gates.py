#!/usr/bin/env python3
"""KILL.md, 5.7: is the start right for gates of any size? gates.py <out.tsv> <asap7 chain> <coverage ring_1k.tran.txt> <main's vs-driver> <vs-driver>...
Chains of 70 to 300 inverters and random logic of 60 to 250 gates, forty a family, drawn by `random.Random("gate <family> <k>")`: BSIM-CMG of 14 to 60 nm, 1 to 20 fins
and an oxide of 0.8 to 1.3 nm; BSIM4 with `igcmod` 1 or 2, `igbmod` 0 or 1, under 1.2 to 2.4 nm; PSP103 with `swigate` and 0.01 to 100 times a leak of 10 nA.
One row a circuit: iterations at rest and the farthest volt from main's point, for every driver."""
import concurrent.futures
import random
import re
import subprocess
import sys
import tempfile

out, chain, ring, *drivers = sys.argv[1:]


def words(path, model, sign):
    for line in open(path):
        if line.startswith("card") and f" {model} " in line and (("type=-1" in line) == (sign == "p")):
            return re.sub(r"^card \S+ \S+ \d+ ", "", line.strip())


def draw(family, k):
    d = random.Random(f"gate {family} {k}")
    if family == "finfet":
        top, length, fins, oxide = round(d.uniform(0.5, 0.8), 3), d.uniform(14e-9, 60e-9), d.randint(1, 20), d.uniform(0.8e-9, 1.3e-9)
        cards = {s: "bsimcmg {} " + re.sub(r"\beot=\S+", f"eot={oxide:.4g}", re.sub(r"\bnfin=\S+", f"nfin={float(fins)}", re.sub(r"\bl=\S+", f"l={length:.4g}", words(chain, "bsimcmg", s)))) for s in "np"}
        note = f"l {length * 1e9:.0f} nm, {fins} fins, eot {oxide * 1e9:.2f}"
    elif family == "bsim4":
        top, oxide, how, body = round(d.uniform(0.8, 1.3), 3), d.uniform(1.2e-9, 2.4e-9), d.choice((1, 2)), d.choice((0, 1))
        cards = {s: "bsim4va {} " + re.sub(r"\btox([em])=\S+", rf"tox\1={oxide:.4g}", words(ring, "bsim4va", s)) + f" igcmod={how}.0 igbmod={body}.0 pigcd=1.0" for s in "np"}
        note = f"toxe {oxide * 1e9:.2f} nm, igcmod {how}, igbmod {body}"
    else:
        top, leak = round(d.uniform(0.9, 1.3), 3), 1e-8 * 10 ** d.uniform(-2, 2)
        cards = {s: "psp103 {} geometry l=1e-07 w=4e-07 parameters type=" + ("-1.0" if s == "p" else "1.0") + f" swgeo=1.0 swigate=1.0 iginvlw={leak:.4g} igovw={leak:.4g}" for s in "np"}
        note = f"leak {leak:.2g} A"
    lines, nodes, count = [f"vdc vdd 0 {top!r}"], {"vdd": None}, [0]

    def mos(sign, drain, gate, source):
        for node in (drain, gate, source):
            if node != "0":
                nodes.setdefault(node)
        count[0] += sign == "n"
        lines.append(f"x {sign} {float(d.randint(1, 3))} {drain} {gate} {source} {'0' if sign == 'n' else 'vdd'}" + (" 0" if family == "finfet" else ""))

    ready = []
    for i in range(1 if k % 2 else 5):
        lines.append(f"vdc i{i} 0 {(round(top * d.uniform(0, 1), 3) if k % 4 == 1 else d.choice((0.0, top)))!r}")
        nodes.setdefault(f"i{i}")
        ready.append(f"i{i}")
    for g in range(d.randint(70, 300) if k % 2 else d.randint(60, 250)):
        inputs = ready[-1:] if k % 2 else d.sample(ready[-40:], min(len(ready), d.choice((1, 2, 2, 3))))
        nand = d.random() < 0.5
        for sign, rail, series in (("n", "0", nand), ("p", "vdd", not nand)):
            at = f"g{g}"
            for j, one in enumerate(inputs):
                to = rail if not series or j == len(inputs) - 1 else f"g{g}_{sign}{j}"
                mos(sign, at if series else f"g{g}", one, to)
                at = to
        ready.append(f"g{g}")
    text = [*(f"node {n}" for n in nodes), *(f"card {s} " + cards[s].format(count[0]) for s in "np"), *lines, "op"]
    return f"{family}_{k}", ("chain" if k % 2 else "logic") + ", " + note, "\n".join(text) + "\n"


def solve(driver, text):
    with tempfile.TemporaryDirectory() as room:
        open(f"{room}/d", "w").write(text)
        try:
            ended = subprocess.run([driver, f"{room}/d", f"{room}/o", "workers=1", "repeats=1"], capture_output=True, timeout=200)
            said = open(f"{room}/o").read()
        except subprocess.TimeoutExpired:
            return "over the limit", None
        except FileNotFoundError:
            return "refused: " + ended.stderr.decode(errors="replace")[:80], None
    rungs = re.search(r"^continuation (\S+) (.*)$", said, re.M)
    names = re.search(r"^columns (?:all )?(.*)$", said, re.M)[1].split()
    row = re.search(r"^row (.*)$", said, re.M)
    volts = {n: float(v) for n, v in zip(names, row[1].split()) if n.startswith("v(")} if row and rungs[1] != "null" else None
    return f"{rungs[1]} {sum(int(v) for v in re.findall(r'=(\d+)', rungs[2]))}", volts


def look(job):
    name, note, text = draw(*job)
    found = [solve(driver, text) for driver in drivers]
    row = [name, note]
    for how, volts in found:
        first = found[0][1]
        row += [how, f"{max(abs(volts[n] - first[n]) for n in first):.1e}" if volts and first else ""]
    return row


with concurrent.futures.ThreadPoolExecutor(6) as crew, open(out, "w") as file:
    for row in crew.map(look, [(family, k) for family in ("finfet", "bsim4", "psp103") for k in range(40)]):
        print(*row, sep="\t", file=file, flush=True)
