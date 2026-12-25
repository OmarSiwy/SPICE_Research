"""One device of every kind with nodes of its own, every terminal given one
voltage under `uic`: nothing drives a current, so nothing may move. ngspice
takes a device's volts from its outer nodes there (`MOS1getic` and the like), so
the nodes inside stand where the outer ones do.

    python3 research/models/given_start.py OURS NGSPICE FOLDER [SKY130 GF180]

OURS is a `circuit-spice` of every model; SKY130 is `sky130.lib.spice`, GF180 `sm141064.ngspice`, whose plain
transistors, drawn, are then asked too. Prints per kind the most volts any given
node moved in 100 ps in ngspice, and in ours alone, two alike and three alike (which are
closed over their inner nodes, docs/DECISIONS.md DN4). Exits 1 where ours stopped or moved by 1 uV
more than ngspice. BSIM3 is not here: the core has no charges of it, so no transient.

Then each of them conducting, its control node 1 pF at half a volt or two of drive: how far its first two terminals are from ngspice's
at 2, 10, 30 and 100 ps. Bipolars, but for HICUM, also without the capacitance of their substrate, which ngspice starts at 0 V whatever its nodes have.

Then a ring of five inverters of each old level, its transistors with resistances, from given volts: when
its first node crosses half the supply in the first two periods, and how far ours is from ngspice then, in parts of a period.
"""

import bisect
import csv
import pathlib
import re
import subprocess
import sys

MOS = "m{k} d{k} g{k} s{k} b{k} n w=10u l=1u nrd=1 nrs=1"
FOUR, THREE, TWO = "dgsb", "dgs", "ac"
KINDS = {
    "mos1 rsh": (MOS, FOUR, "nmos(level=1 vto=0.5 kp=100u tox=1e-8 rsh=70 cgdo=3e-10 cgso=3e-10 cj=1m)"),
    "mos1 rd rs": (MOS, FOUR, "nmos(level=1 vto=0.5 kp=100u tox=1e-8 rd=20 rs=20 cgdo=3e-10 cgso=3e-10)"),
    "mos2 rsh": (MOS, FOUR, "nmos(level=2 vto=0.5 kp=100u tox=1e-8 nsub=1e16 rsh=70 cgdo=3e-10 cgso=3e-10 cj=1m)"),
    "mos3 rsh": (MOS, FOUR, "nmos(level=3 vto=0.5 kp=100u tox=1e-8 nsub=1e16 rsh=70 cgdo=3e-10 cgso=3e-10 cj=1m)"),
    "mos6 rsh": (MOS, FOUR, "nmos(level=6 vto=0.5 tox=1e-8 rsh=70 cgdo=3e-10 cgso=3e-10 cj=1m)"),
    "mos9 rsh": (MOS, FOUR, "nmos(level=9 vto=0.5 kp=100u tox=1e-8 nsub=1e16 rsh=70 cgdo=3e-10 cgso=3e-10 cj=1m)"),
    "bsim1 rsh": (MOS, FOUR, "nmos(level=4 vfb=-0.8 phi=0.7 k1=0.5 muz=500 tox=0.02 vdd=5 rsh=70 cgdo=3e-10 cgso=3e-10 cj=1m)"),
    "bsim2 rsh": (MOS, FOUR, "nmos(level=5 vfb=-0.8 phi=0.7 k1=0.5 mu0=500 tox=0.02 vdd=5 vgg=5 vbb=5 rsh=70 cgdo=3e-10 cgso=3e-10 cj=1m)"),
    "bsim4 rsh": (MOS, FOUR, "nmos(level=14 version=4.8.2 toxe=3n rsh=70)"),
    "bsim4 rgate rbody": (MOS, FOUR, "nmos(level=14 version=4.8.2 toxe=3n rsh=70 rgatemod=1 rshg=10 rbodymod=1)"),
    "bsim4 bare": (MOS, FOUR, "nmos(level=14 version=4.8.2 toxe=3n)"),
    "psp103": (MOS, FOUR, "psp103va(type=1 toxo=3e-9)"),
    "jfet": ("j{k} d{k} g{k} s{k} n", THREE, "njf(level=1 beta=1m vto=-2 rd=50 rs=50 cgs=1p cgd=1p)"),
    "jfet2": ("j{k} d{k} g{k} s{k} n", THREE, "njf(level=2 beta=1m vto=-2 rd=50 rs=50 cgs=1p cgd=1p)"),
    "mes": ("z{k} d{k} g{k} s{k} n", THREE, "nmf(level=1 beta=1m vto=-2 rd=50 rs=50 cgs=1p cgd=1p)"),
    "mesa": ("z{k} d{k} g{k} s{k} n l=1u w=20u", THREE, "nmf(level=2 rd=50 rs=50 rg=20)"),
    "hfet1": ("z{k} d{k} g{k} s{k} n l=1u w=10u", THREE, "nhfet(level=5 rd=60 rs=60 rg=10)"),
    "hfet2": ("z{k} d{k} g{k} s{k} n l=1u w=10u", THREE, "nhfet(level=6 rd=60 rs=60)"),
    "bipolar": ("q{k} d{k} g{k} s{k} b{k} n", FOUR, "npn(is=1e-16 bf=100 rb=100 rc=50 re=1 cje=1p cjc=1p tf=10p cjs=1p)"),
    "vbic": ("q{k} d{k} g{k} s{k} b{k} n", FOUR, "npn(level=4 is=1e-16 ibei=1e-18 iben=5e-15 ibci=2e-17 ibcn=5e-15 rcx=10 rci=60 rbx=10 rbi=40 re=2 rs=20 rbp=40 isp=1e-15 cje=1e-13 cjc=2e-14 cjep=1e-13 cjcp=4e-13 tf=1e-11)"),
    "hicum2": ("q{k} d{k} g{k} s{k} b{k} n", FOUR, "npn(level=8 rbx=10 rbi0=20 rcx=10 re=5 cjei0=10f cjci0=10f)"),
    "diode": ("d{k} a{k} c{k} n", TWO, "d(is=1e-14 rs=100 cjo=1p tt=1n)"),
}


def of_kits(sky130, gf180):
    """The plain transistors of both kits, 1 um wide and drawn: areas, perimeters and squares of an end 0.29 um long."""
    drawn = "ad={a} as={a} pd={p} ps={p} nrd=0.29 nrs=0.29"
    sky = [f".lib {sky130} tt", ".options wnflag=1"]
    gf = [f".include {pathlib.Path(gf180).parent / 'design.ngspice'}", f".lib {gf180} typical"]
    kinds = {}
    for name in ("sky130_fd_pr__nfet_01v8", "sky130_fd_pr__pfet_01v8", "sky130_fd_pr__nfet_01v8_lvt", "sky130_fd_pr__nfet_g5v0d10v5"):
        kinds[name] = ("x{k} d{k} g{k} s{k} b{k} " + f"{name} l={0.5 if 'g5' in name else 0.35 if 'lvt' in name else 0.15} w=1 " + drawn.format(a=0.29, p=2.58), FOUR, sky)
    for name in ("nfet_03v3", "pfet_03v3"):
        kinds[name] = ("x{k} d{k} g{k} s{k} b{k} " + f"{name} l=0.28u w=1u " + drawn.format(a="0.29p", p="2.58u"), FOUR, gf)
    return kinds


def deck(line, terminals, card, copies):
    """The first terminal behind a resistor from a source, every other one on a capacitor alone, all at 2 V."""
    text = ["given", *([f".model n {card}"] if isinstance(card, str) else card), "vd sup 0 2"]
    given = ["v(sup)=2"]
    for k in range(1, copies + 1):
        text.append(line.format(k=k))
        for t in terminals:
            text.append(f"r{t}{k} sup {t}{k} 1k" if t == terminals[0] else f"c{t}{k} {t}{k} 0 5f")
            given.append(f"v({t}{k})=2")
    return "\n".join(text + [".ic " + " ".join(given)]) + "\n"


def ring(level):
    """Five inverters whose nodes start at either supply, the odd pair at the same one."""
    more = "" if level in (1, 6) else "nsub=1e16 "
    text = ["ring"] + [f".model {name} {kind}(level={level} vto={vto} kp={kp} tox=1e-8 {more}rsh=70 cgdo=3e-10 cgso=3e-10 cj=1m)" for name, kind, vto, kp in (("n", "nmos", 0.5, "100u"), ("p", "pmos", -0.5, "40u"))]
    if level == 6:
        text = [line.replace("kp=100u", "kc=50u").replace("kp=40u", "kc=20u") for line in text]
    text += ["vd sup 0 3", ".options reltol=1e-5 abstol=1e-12 vntol=1e-8 chgtol=1e-17"]
    for k in range(5):
        after = (k + 1) % 5
        text += [f"mp{k} a{after} a{k} sup sup p w=20u l=1u ad=20p as=20p nrd=1 nrs=1", f"mn{k} a{after} a{k} 0 0 n w=8u l=1u ad=8p as=8p nrd=1 nrs=1", f"c{k} a{k} 0 20f"]
    return "\n".join(text + [".ic v(sup)=3 " + " ".join(f"v(a{k})={3 * (k % 2)}" for k in range(5))]) + "\n"


def crossings(folder, text, program, ngspice):
    """The times at which a0 crosses 1.5 V, or what the program said."""
    path, out = folder / "ring.sp", folder / "ring.csv"
    out.unlink(missing_ok=True)
    if ngspice:
        path.write_text(text + f".control\noption numdgt=12\ntran 2p 20n 0 2p uic\nset wr_singlescale\nwrdata {out} v(a0)\nquit\n.endc\n.end\n")
        said = subprocess.run([program, "-b", str(path)], capture_output=True, text=True, timeout=300)
        points = [tuple(map(float, line.split()[:2])) for line in out.read_text().splitlines()] if out.exists() else []
    else:
        path.write_text(text + ".tran 2p 20n 0 2p uic\n.end\n")
        said = subprocess.run([program, str(path), f"out={out}"], capture_output=True, text=True, timeout=300)
        table = list(csv.reader(out.open())) if out.exists() else []
        points = [(float(row[0]), float(row[table[0].index("v(a0)")])) for row in table[1:]] if table else []
    if len(points) < 3 or "NOT COMPLETE" in said.stdout:
        stop = re.search("NOT COMPLETE.*|refused.*|error.*", said.stdout + said.stderr, re.I)
        return stop[0][:70] if stop else "no answer"
    return [t + (1.5 - v) * (u - t) / (w - v) for (t, v), (u, w) in zip(points, points[1:]) if (v - 1.5) * (w - 1.5) < 0]


def moved(folder, terminals, text, program, ngspice):
    """The most volts a terminal of the first device left its 2 V by, or what the program said."""
    names = [f"v({t}1)" for t in terminals]
    path, out = folder / "deck.sp", folder / "out.csv"
    out.unlink(missing_ok=True)
    if ngspice:
        path.write_text(text + f".control\nset wr_singlescale\nset wr_vecnames\noption numdgt=12\ntran 1p 100p uic\nwrdata {out} {' '.join(names)}\nquit\n.endc\n.end\n")
        mode = ["-D", "ngbehavior=hsa"] if "sky130" in text else []
        said = subprocess.run([program, *mode, "-b", str(path)], capture_output=True, text=True, timeout=60)
        rows = [line.split() for line in out.read_text().splitlines()[1:]] if out.exists() else []
        rows = [row[1:] for row in rows]
    else:
        path.write_text(text + ".tran 1p 100p uic\n.end\n")
        said = subprocess.run([program, str(path), f"out={out}"], capture_output=True, text=True, timeout=60)
        table = list(csv.reader(out.open())) if out.exists() else []
        rows = [[row[table[0].index(name)] for name in names] for row in table[1:]] if table else []
    if not rows or "NOT COMPLETE" in said.stdout:
        stop = re.search("NOT COMPLETE.*|refused.*|error.*", said.stdout + said.stderr, re.I)
        return stop[0][:70] if stop else "no answer"
    return max(abs(float(value) - 2) for row in rows for value in row)


def across(kind, line, terminals, card):
    """The deck of one device that conducts from its start on."""
    text = deck(line, terminals, card, 1)
    if kind == "diode":
        return text.replace("cc1 c1 0 5f", "vc1 c1 0 0").replace("v(c1)=2", "v(c1)=0").replace("v(a1)=2", "v(a1)=0.9")
    drive, source = (0.85, 0) if line[0] == "q" else (0.5, 2) if "pfet" in kind else (0.3 if line[0] in "jz" else 1.5, 0)
    text = text.replace("v(g1)=2", f"v(g1)={drive}").replace("cg1 g1 0 5f", "cg1 g1 0 1p")
    for t in "sb":
        text = text.replace(f"v({t}1)=2", f"v({t}1)={source}").replace(f"c{t}1 {t}1 0 5f", f"v{t}1 {t}1 0 {source}")
    return text.replace("vd sup 0 2", "vd sup 0 0").replace("v(sup)=2", "v(sup)=0").replace("v(d1)=2", "v(d1)=0") if source else text


def waves(folder, text, names, program, ngspice):
    """The points of a run, time first, or None."""
    path, out = folder / "deck.sp", folder / "out.csv"
    out.unlink(missing_ok=True)
    if ngspice:
        path.write_text(text + f".control\nset wr_singlescale\nset wr_vecnames\noption numdgt=12\ntran 1p 100p uic\nwrdata {out} {' '.join(names)}\nquit\n.endc\n.end\n")
        subprocess.run([program, *(["-D", "ngbehavior=hsa"] if "sky130" in text else []), "-b", str(path)], capture_output=True, timeout=60)
        return [[float(value) for value in line.split()] for line in out.read_text().splitlines()[1:]] if out.exists() else None
    path.write_text(text + ".tran 1p 100p uic\n.end\n")
    said = subprocess.run([program, str(path), f"out={out}"], capture_output=True, text=True, timeout=60)
    if "NOT COMPLETE" in said.stdout or not out.exists():
        return None
    table = list(csv.reader(out.open()))
    return [[float(row[0])] + [float(row[table[0].index(name)]) for name in names] for row in table[1:]]


def apart(a, b, time):
    """The most volts two runs of the same nodes are apart at `time`, each on a line between its points."""
    ends = []
    for run in (a, b):
        at = min(max(bisect.bisect([row[0] for row in run], time), 1), len(run) - 1)
        before, after = run[at - 1], run[at]
        share = (time - before[0]) / (after[0] - before[0])
        ends.append([x + share * (y - x) for x, y in zip(before[1:], after[1:])])
    return max(abs(x - y) for x, y in zip(*ends))


def main():
    ours, ngspice, folder = sys.argv[1], sys.argv[2], pathlib.Path(sys.argv[3]).resolve()
    folder.mkdir(parents=True, exist_ok=True)
    wrong = 0
    kits = of_kits(*sys.argv[4:6]) if len(sys.argv) > 4 else {}
    for kind, (line, terminals, card) in (KINDS | kits).items():
        found = [moved(folder, terminals, deck(line, terminals, card, 1), ngspice, True)]
        found += [moved(folder, terminals, deck(line, terminals, card, copies), ours, False) for copies in (1, 2, 3)]
        wrong += any(isinstance(volts, str) or volts > 1e-6 + (0 if isinstance(found[0], str) else found[0]) for volts in found[1:])
        print(f"{kind}: " + ", ".join(f"{who} {volts if isinstance(volts, str) else format(volts, '.2g')}" for who, volts in zip(("ngspice", "ours alone", "two alike", "three alike"), found)))
    bare = {f"{kind}, no substrate": (line, terminals, re.sub(r" (cjs|cjcp|cjep)=\S+?(?=[ )])", "", card)) for kind, (line, terminals, card) in KINDS.items() if kind in ("bipolar", "vbic")}
    for kind, (line, terminals, card) in (KINDS | bare | kits).items():
        text, names = across(kind, line, terminals, card), [f"v({t}1)" for t in terminals[:2]]
        want, got = waves(folder, text, names, ngspice, True), waves(folder, text, names, ours, False)
        print(f"{kind}, conducting: " + ("ngspice has none" if not want else "ours stopped" if not got else "off by " + " ".join(f"{apart(want, got, time):.4f}" for time in (2e-12, 1e-11, 3e-11, 1e-10))))
    for level in (1, 2, 3, 6, 9):
        text = ring(level)
        want, got = crossings(folder, text, ngspice, True), crossings(folder, text, ours, False)
        if isinstance(want, str) or isinstance(got, str) or min(len(want), len(got)) < 5:
            print(f"ring of mos{level}: ngspice {want if isinstance(want, str) else len(want)}, ours {got if isinstance(got, str) else len(got)} crossings")
            wrong += 1
            continue
        period = want[4] - want[2]
        print(f"ring of mos{level}: period {period * 1e9:.4f} ns, ours off by " + ", ".join(f"{(b - a) / period:+.1e}" for a, b in zip(want[:5], got[:5])))
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main())
