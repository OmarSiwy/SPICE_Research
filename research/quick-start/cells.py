#!/usr/bin/env python3
"""KILL.md, 5: where the cells of a circuit stand at rest: cells.py <out.tsv> <main's vs-driver> <the new one> <ngspice> <bsimcmg.osdi> <deck.txt>...
Each deck's operating point as it is and with every nodeset taken out, by both drivers and by ngspice. A cell is a pair of nodes q and qb or n, s and t, l and lb,
x and y of one number. It is in the middle where the two stand under a tenth of the largest volt apart. `told` is what C15 counts and what the deck is told."""
import concurrent.futures
import os
import re
import subprocess
import sys
import tempfile

PAIRS = ((r"q(\d+_\d+|\d+)", "qb{}"), (r"q(\d+_\d+)", "n{}"), (r"s(\d+)", "t{}"), (r"l(\d+)", "lb{}"), (r"x(\d+)", "y{}"), (r"y(\d+)", "z{}"), (r"q", "qb"), (r"sh", "rh"))


def ours(driver, text):
    with tempfile.TemporaryDirectory() as room:
        open(f"{room}/d", "w").write(text)
        try:
            subprocess.run([driver, f"{room}/d", f"{room}/o", "workers=1", "repeats=1"], capture_output=True, timeout=250)
            said = open(f"{room}/o").read()
        except (subprocess.TimeoutExpired, FileNotFoundError):
            return None, 0
    if "\nstatus complete" not in said:
        return None, 0
    names = re.search(r"^columns (?:all )?(.*)$", said, re.M)[1].split()
    row = re.search(r"^row (.*)$", said, re.M)[1].split()
    told = re.search(r"^undecided (\d+)", said, re.M)
    return {n[2:-1]: float(v) for n, v in zip(names, row) if n.startswith("v(")}, int(told[1]) if told else 0


def spice(ngspice, osdi, text):
    """The same circuit for ngspice: BSIM-CMG by OSDI, BSIM4 its own."""
    out, cards, kelvin, nodes = ["* " + "operating point"], {}, 300.15, []
    for k, line in enumerate(text.splitlines()):
        w = line.split()
        if w[0] == "node":
            nodes.append(w[1])
        elif w[0] == "card":
            place, given = re.search(r"geometry(.*?) parameters (.*)$", line).groups()
            found = re.search(r"\$temperature=(\S+)", given)
            kelvin = float(found[1]) if found else kelvin
            given = re.sub(r"\$temperature=\S+", "", given)
            cards[w[1]] = (w[2], place)
            if w[2] == "bsimcmg":
                out.append(f".model m_{w[1]} bsimcmg_va {given}")
            else:
                sign = "pmos" if re.search(r"\btype=-1", given) else "nmos"
                out.append(f".model m_{w[1]} {sign} level=14 version=4.8 " + re.sub(r"\btype=\S+", "", given))
        elif w[0] == "x":
            model, place = cards[w[1]]
            many = "" if float(w[2]) == 1 else f" m={w[2]}"
            out.append(f"n{k} {' '.join(w[3:7])} m_{w[1]}{many}" if model == "bsimcmg" else f"m{k} {' '.join(w[3:7])} m_{w[1]} {place}{many}")
        elif w[0] in "rc":
            out.append(f"{w[0]}{k} {' '.join(w[1:4])}")
        elif w[0] in ("vdc", "vpulse", "vsine"):
            out.append(f"v{k} {w[1]} {w[2]} {w[3]}")
        elif w[0] == "nodeset":
            out.append(f".nodeset v({w[1]})={w[2]}")
    out += [f".options klu temp={kelvin - 273.15!r}", ".control", f"pre_osdi {osdi}", "op", "print all", "quit", ".endc", ".end"]
    with tempfile.TemporaryDirectory() as room:
        open(f"{room}/d.cir", "w").write("\n".join(out) + "\n")
        try:
            said = subprocess.run([ngspice, "-b", "d.cir"], cwd=room, capture_output=True, timeout=250).stdout.decode(errors="replace")
        except subprocess.TimeoutExpired:
            return None
    volts = {n: float(v) for n, v in re.findall(r"^(\S+) = (\S+)$", said, re.M) if re.match(r"^[-+\d.]+(e[-+]?\d+)?$", v)}
    return volts if all(n.lower() in volts for n in nodes) else None


def look(job):
    deck, bare = job
    text = re.sub(r"(?m)^(watch|census|toggle|crossing) .*\n?", "", open(deck).read())
    text = re.sub(r"(?m)^(tran|ac|dc) .*$", "op", text)
    if bare:
        text = re.sub(r"(?m)^nodeset .*\n?", "", text)
    sets = {l.split()[1]: float(l.split()[2]) for l in text.splitlines() if l.startswith("nodeset")}
    name = "/".join(deck.split("/")[-2:])[:-4]
    (a, told_a), (b, told_b) = ours(sys.argv[2], text), ours(sys.argv[3], text)
    if a is None or b is None:
        return [name, bare, f"no point: main {a is None}, new {b is None}"]
    n = spice(sys.argv[4], sys.argv[5], text)
    cells = [(p, other.format(*m.groups())) for p in a for form, other in PAIRS if (m := re.fullmatch(form, p)) and other.format(*m.groups()) in a]
    top = max(map(abs, a.values()))

    def side(v, cell):
        apart = v[cell[0].lower() if v is n else cell[0]] - v[cell[1].lower() if v is n else cell[1]]
        return 0 if abs(apart) < top / 10 else 1 if apart > 0 else -1

    sides = [[side(v, c) if v else None for c in cells] for v in (a, b, n)]
    asked = [(lambda d: 0 if d == 0 else 1 if d > 0 else -1)(sets.get(p, sets.get(q, 0)) - sets.get(q, 0)) if p in sets or q in sets else None for p, q in cells]
    row = [name, bare, len(cells), sum(s is not None for s in asked), told_a, told_b]
    for s in sides:
        row += [s.count(0) if s and s[0] is not None else "none"]
    row += [sum(x * y < 0 for x, y in zip(*sides[:2])), sum(x == 0 and y != 0 for x, y in zip(*sides[:2])), sum(x == 0 and y != 0 and w == y for x, y, w in zip(sides[0], sides[1], asked)),
            sum(y == 0 and x != 0 for x, y in zip(*sides[:2])), "" if n is None else sum(x * y < 0 for x, y in zip(sides[1], sides[2]))]
    for v in (a, b, n):
        row.append("" if v is None else sum(w is not None and side(v, c) == w for c, w in zip(cells, asked)))
    return row


if __name__ == "__main__":
    jobs = [(deck, bare) for deck in sys.argv[6:] for bare in (False, True)]
    with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("AT_ONCE", "6"))) as crew, open(sys.argv[1], "w") as file:
        print(*"deck bare cells asked told_main told_new middle_main middle_new middle_ngspice other_side main_middle_new_side as_asked main_side_new_middle new_against_ngspice asked_main asked_new asked_ngspice".split(), sep="\t", file=file)
        for row in crew.map(look, jobs):
            print(*row, sep="\t", file=file, flush=True)
