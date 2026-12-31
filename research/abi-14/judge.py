#!/usr/bin/env python3
"""A model of two compilers in whole decks: the same deck by two builds of `circuit-spice`, one of them with `-Dcore-models=<folder>`.

    python3 -I research/abi-14/judge.py <circuit-spice of VerA's models> <the other's> <into> [threads=1,8] [decks=<file of paths>] [<part of a deck's name>...]

Every deck of `CIRCUITS`, once an analysis of its line, is written into <into> as `<model>.<circuit>.<analysis>.cir`, which anybody can run; with `decks`
those of the file are judged in their place. A line a deck:
`same` (the bytes of every plot), `near` (rows equal, every value within a tenth of Newton's tolerance, 1e-4 of itself and 1e-7 V or 1e-13 A), `far` with
the worst column in tenths of the tolerance, `steps` for a transient of another number of points, with the change in per cent and the worst column where the
later run is read at the first one's times, `refused` or `failed` with the first sentence. Exit 1 where one is `far`, refused by one side alone, over 2% off
in steps, or not the same at the numbers of threads.
"""
import array
import bisect
import os
import re
import subprocess
import sys

PSP = "swigate=1 iginvlw=1e6 rtho=2e4 ctho=1e-13"
FINS = "level=72 rgatemod=1 rdsmod=1"
HICUM2 = "c10=2e-32 qp0=2e-14 t0=5e-12 ibeis=1e-19 rbx=10 rbi0=20 rcx=10 re=5 rsu=100 cjei0=8e-15 cjci0=2e-15 kf=1e-9 af=2"
HICUM0 = "is=1e-17 rbi0=70 rbx=9 re=12 rcx=9 rci0=128 ibes=1e-19 cje0=5e-15 cjci0=3e-15 t0=3e-12"
VARACTOR = "level=1000 lmin=0.1u lmax=10u wmin=0.1u wmax=100u vfbo=-0.04 nsubo=3.8e23 rshs=700 rend=4e-4 uac=0.06 cfrl=1e-9 toxo=2.2n rshg=5 rpv=1e-11 swigate=1 lov=2e-8 iginvlw=1e6 igovw=1e6"
R3 = "rsh=100 xw=0.02 xl=0.01 rc=20 ca=1e-15 cp=2e-16 tc1=1e-3 tc2=1e-6 ecrit=2 dfinf=0.05 dp=2 kfn=1e-12 afn=2 bfn=1 gth0=1e-6 cth0=1e-12"
CLOCK = "pulse({low} {high} 0.2n 0.05n 0.05n 1n 2.5n)"


def stage(supply, low, high, load, device, card):
    """A transistor that pulls `load` down from `supply`, its input moving from `low` to `high`."""
    bias = low + 0.7 * (high - low)
    return (f"vd s 0 {supply}\nrl s d {load}\ncl d 0 5f\nvin in 0 dc {bias} ac 1 {CLOCK.format(low=low, high=high)}\nrg in g 50\n{device}\n{card}\n",
            {"op": ".op", "dc": f".dc vin {low} {high} {(high - low) / 40}", "ac": ".ac dec 4 1k 100g", "noise": ".noise v(d) vin dec 3 1 10g", "tran": ".tran 10p 6n"})


def ring(supply, count, cell, cards):
    """An odd number of inverters `cell` around, started by a kick."""
    cells = "".join(cell.format(n=n, i=f"n{n}", o=f"n{(n + 1) % count}") + f"c{n} n{n} 0 2f\n" for n in range(count))
    return f"vd s 0 {supply}\n{cells}{cards}\nik n0 0 pulse(0 50u 1p 1p 1p 10p 1)\n", {"op": ".op", "tran": ".tran 2p 1n"}


def driven(text, analyses):
    return text + "\n", analyses


SMALL = {"op": ".op", "ac": ".ac dec 4 1k 100g", "noise": ".noise v(b) vin dec 3 1 10g", "tran": ".tran 10p 6n"}
MOS = "m1 d g 0 0 m "
CIRCUITS = {
    # the linear ones
    "resistor.ladder": driven("vin a 0 dc 1 ac 1 sin(0 1 1g)\nr1 a b 1k tc1=1e-3\nr2 b c 2k\nr3 c 0 5k m=2\nr4 b 0 rm 10k\n.model rm r(kf=1e-12 af=2 tc1=2e-3)\nc1 b 0 1p\nc2 c b 0.3p\n.temp 60", dict(SMALL, dc=".dc vin -1 1 .1")),
    "inductor.tank": driven("vin a 0 dc 1 ac 1 pulse(0 1 0.1n 0.05n 0.05n 1n 2.5n)\nr1 a b 50\nl1 b c 2n\nc1 c 0 1p\nr2 c 0 1k\nl2 c 0 5n\nr3 d 0 75\nl3 d 0 5n\nk1 l2 l3 0.7", SMALL),
    "sources.loop": driven("vin a 0 dc .3 ac 1 sin(.3 .2 500meg)\nr1 a b 1k\nc1 b 0 0.5p\ne1 c 0 b 0 -4\nr2 c d 1k\nc2 d 0 0.2p\ng1 e 0 d 0 1m\nr3 e 0 2k\nvs e f 0\nr4 f 0 3k\nf1 h 0 vs 2\nr5 h 0 1k\nh1 i 0 vs 500\nr6 i b 10k", dict(SMALL, dc=".dc vin -1 1 .1")),
    "ideal_switch.chopper": driven("vin a 0 dc 1 ac 1\nvc k 0 dc 1 pulse(0 1 0.2n 0.1n 0.1n 1n 2.5n)\ns1 a b k 0 sw\nr1 b 0 1k\nc1 b 0 1p\n.model sw sw(vt=.5 vh=.1 ron=10 roff=1meg)", dict(SMALL, dc=".dc vc 0 1 .05")),
    # the larger ones
    "psp103.stage": stage(1.2, 0, 1.2, "2k", MOS + "w=2u l=0.1u", ".model m psp103va type=1 " + PSP),
    "psp103.ring": ring(1.2, 5, "mn{n} {o} {i} 0 0 mn w=1u l=0.1u\nmp{n} {o} {i} s s mp w=2u l=0.1u\n", ".model mn psp103va type=1\n.model mp psp103va type=-1"),
    "psp103.overlap": ring(1.2, 5, "mn{n} {o} {i} 0 0 mn w=1u l=0.13u\nmp{n} {o} {i} s s mp w=2u l=0.13u\n", ".model mn psp103va type=1 lov=2e-8 rshg=5 rgo=10\n.model mp psp103va type=-1 lov=2e-8 rshg=5 rgo=10"),
    "psp103t.stage": stage(1.2, 0, 1.2, "2k", MOS + "w=2u l=0.1u", ".model m psp103tva type=1 " + PSP),
    "psp104.stage": stage(1.2, 0, 1.2, "2k", MOS + "w=2u l=0.1u", ".model m psp104va type=1 " + PSP),
    "psp104t.stage": stage(1.2, 0, 1.2, "2k", MOS + "w=2u l=0.1u", ".model m psp104tva type=1 " + PSP),
    "bsimcmg.stage": stage(0.8, 0, 0.8, "5k", MOS + "nfin=3 l=20n", ".model m nmos " + FINS),
    "bsimcmg.plain": ring(0.8, 5, "mn{n} {o} {i} 0 0 mn nfin=3 l=20n\nmp{n} {o} {i} s s mp nfin=3 l=20n\n", ".model mn nmos level=72\n.model mp pmos level=72"),
    "bsimcmg.heated": stage(0.8, 0, 0.8, "5k", MOS + "nfin=3 l=20n", ".model m nmos level=72 shmod=1 rth0=0.05 cth0=1e-7"),
    "juncap200.clamp": driven("vin a 0 dc .6 ac 1 pulse(-1 1 0.2n 0.05n 0.05n 1n 2.5n)\nr1 a b 1k\nd1 b 0 m ab=1e-12 ls=1e-6 lg=1e-6\n.model m juncap200", dict(SMALL, dc=".dc vin -2 1 .1")),
    "hicumL2_va.stage": stage(1.5, 0.5, 0.95, "500", "q1 d g 0 0 m", ".model m hicuml2va " + HICUM2),
    "hicumL2_va.heated": stage(1.5, 0.5, 0.95, "500", "n1 d g 0 0 m", ".model m hicuml2va flsh=2 rth=3000 cth=1e-12 " + HICUM2),
    "hicumL0.stage": stage(1.5, 0.5, 0.95, "500", "q1 d g 0 0 m", ".model m hicuml0va " + HICUM0),
    "hicumL0.heated": stage(1.5, 0.5, 0.95, "500", "q1 d g 0 0 m", ".model m hicuml0va flsh=1 rth=1500 cth=1e-12 " + HICUM0),
    "mextram.stage": stage(2, 0.5, 0.9, "500", "q1 d g 0 0 m", ".model m bjt505_va"),
    "mextram_t.stage": stage(2, 0.5, 0.9, "500", "n1 d g 0 0 t m", ".model m bjt505t_va rth=300 cth=1e-9"),
    "hisimhv_va.stage": stage(5, 0, 5, "2k", "n1 d g 0 0 0 0 m w=10u l=1u", ".model m hisimhv_va"),
    "hisimhv_va.level73": stage(5, 0, 5, "2k", "m1 d g 0 0 0 0 m w=10u l=1u", ".model m nmos level=73"),
    "hisim2_va.stage": stage(1.2, 0, 1.2, "2k", MOS + "w=2u l=0.1u ad=1p as=1p pd=4u ps=4u", ".model m nmos level=68"),
    "hisimsoi.stage": stage(1.2, 0, 1.2, "2k", "n1 d g 0 0 0 0 m w=2u l=0.1u", ".model m hisimsoi_va"),
    "hisimsotb.stage": stage(1.2, 0, 1.2, "2k", "n1 d g 0 0 m w=2u l=0.1u", ".model m hisimsotb_va"),
    "bsimbulk.stage": stage(1.2, 0, 1.2, "2k", "n1 d g 0 0 0 m w=2u l=0.1u", ".model m bsimbulk"),
    "bsimimg.stage": stage(0.9, 0, 0.9, "2k", "n1 d g 0 0 0 m w=1u l=30n", ".model m bsimimg"),
    "bsimsoi_va.stage": stage(1.2, 0, 1.2, "2k", "n1 d g 0 0 0 0 m w=2u l=0.1u", ".model m bsimsoi"),
    "b3soidd.stage": stage(1.5, 0, 1.5, "2k", MOS + "w=2u l=0.25u", ".model m nmos level=56 rsh=5"),
    "b3soifd.stage": stage(1.5, 0, 1.5, "2k", MOS + "w=2u l=0.25u", ".model m nmos level=55 rsh=5"),
    "l_utsoi.stage": stage(1.0, 0, 1.0, "2k", MOS + "w=1u l=0.1u", ".model m l_utsoi swscale=1 " + PSP),
    "l_utsoi.heated": stage(1.0, 0, 1.0, "2k", MOS + "w=1u l=0.1u", ".model m l_utsoi swscale=1 swshe=1 " + PSP),
    "diode_cmc.clamp": driven("vin a 0 dc .7 ac 1 pulse(-1 1 0.2n 0.05n 0.05n 1n 2.5n)\nr1 a b 1k\nd1 b 0 m\n.model m diode_cmc rsbot=1e-10", dict(SMALL, dc=".dc vin -2 1 .1")),
    "mosvar.tuned": driven("vin a 0 dc .5 ac 1 pulse(-1 1 0.2n 0.05n 0.05n 1n 2.5n)\nr1 a b 1k\nn1 b bi 0 c w=5u l=0.5u m=2\nrb bi 0 100\n.model c mosvar " + VARACTOR, dict(SMALL, dc=".dc vin -1 1 .1")),
    "r2_cmc.divider": driven("vin a 0 dc 1 ac 1 sin(0 1 1g)\nn1 a b m w=1u l=10u\nr1 b 0 1k\nc1 b 0 1p\n.model m r2_cmc rsh=100 tc1=1e-3 p3=0.1 q3=0.2 kfn=1e-12\n.temp 50", dict(SMALL, dc=".dc vin -1 1 .1")),
    "r3_cmc.divider": driven("vin a 0 dc 1 ac 1 sin(0 1 1g)\nn1 a b 0 t r w=1u l=10u a1=4p a2=4p p1=8u p2=8u c1=1 c2=1\nr1 b 0 1k\nc1 b 0 1p\n.model r r3_cmc " + R3 + "\n.temp 85", dict(SMALL, dc=".dc vin -3 3 .2")),
    "asmesd.clamp": stage(1, 0, 1, "1k", "n1 d g 0 t m", ".model m asmesd"),
    # the models that limit
    "diode.clamp": driven("vin a 0 dc .7 ac 1 pulse(-1 1 0.2n 0.05n 0.05n 1n 2.5n)\nr1 a b 1k\nd1 b 0 m\n.model m d(is=1e-14 rs=10 cjo=0.1p tt=10p bv=20 kf=1e-14 af=1)", dict(SMALL, dc=".dc vin -2 1 .1")),
    "diode.zener": driven("vin a 0 dc -8 ac 1 sin(0 8 500meg)\nr1 a b 1k\nd1 b 0 m\n.model m d(is=1e-14 n=1.1 cjo=0.1p bv=5 ibv=1m)", dict(SMALL, dc=".dc vin -8 1 .1")),
    "diode.bridge": driven("vin a c sin(0 5 100meg) dc 2 ac 1\nd1 a b m\nd2 c b m\nd3 0 a m\nd4 0 c m\nr1 b 0 1k\nc1 b 0 5p\n.model m d(is=1e-12 rs=1 cjo=1p tt=1n)", {"op": ".op", "ac": ".ac dec 4 1k 1g", "tran": ".tran 50p 40n"}),
    **{f"{name}.stage": stage(3, 0, 3, "2k", MOS + "w=10u l=1u ad=20p as=20p pd=24u ps=24u", f".model m nmos level={level} {card}") for name, level, card in (
        ("mos1", 1, "vto=0.7 kp=100u gamma=0.4 lambda=0.05 tox=20n cgso=0.2n cgdo=0.2n cj=0.3m cjsw=0.3n kf=1e-25"), ("mos2", 2, "vto=0.7 uo=600 tox=20n nsub=5e16 xj=0.2u cj=0.3m cgso=0.2n cgdo=0.2n kf=1e-25"),
        ("mos3", 3, "vto=0.7 uo=600 tox=20n nsub=5e16 xj=0.2u eta=0.1 theta=0.1 kappa=0.2 cj=0.3m cgso=0.2n cgdo=0.2n kf=1e-25"), ("mos6", 6, "vto=0.7 tox=20n nsub=5e16 cj=0.3m cgso=0.2n cgdo=0.2n"),
        ("mos9", 9, "vto=0.7 uo=600 tox=20n nsub=5e16 xj=0.2u eta=0.1 theta=0.1 kappa=0.2 cj=0.3m"), ("bsim1", 4, "vfb=-0.8 phi=0.7 k1=0.6 muz=500 tox=0.03 vdd=5 dl=0.1 dw=0.1 cgdo=1e-10 cgso=1e-10"),
        ("bsim2", 5, "vfb=-0.8 phi=0.7 k1=0.6 mu0=500 tox=0.03 vdd=5 cgdo=1e-10 cgso=1e-10"), ("bsim3", 49, "tox=9n vth0=0.6 cgso=0.2n cgdo=0.2n"))},
    "mos1.ring": ring(3, 5, "mn{n} {o} {i} 0 0 mn w=2u l=1u\nmp{n} {o} {i} s s mp w=4u l=1u\n", ".model mn nmos level=1 vto=0.7 kp=100u tox=20n cgso=0.2n cgdo=0.2n\n.model mp pmos level=1 vto=-0.7 kp=40u tox=20n cgso=0.2n cgdo=0.2n"),
    "bsim4va.stage": stage(1.2, 0, 1.2, "2k", MOS + "w=2u l=0.1u ad=0.4p as=0.4p pd=4.4u ps=4.4u", ".model m nmos level=54 version=4.8.2 toxe=1.8n vth0=0.35 u0=0.045 k1=0.5 cgso=0.1n cgdo=0.1n"),
    "bsim4va.resistive": stage(1.2, 0, 1.2, "2k", MOS + "w=2u l=0.1u ad=0.4p as=0.4p pd=4.4u ps=4.4u nrd=1 nrs=1", ".model m nmos level=54 version=4.8.2 toxe=1.8n vth0=0.35 rdsmod=1 rsh=5 rgatemod=1 rbodymod=1 trnqsmod=0"),
    "bsim4va.ring": ring(1.2, 5, "mn{n} {o} {i} 0 0 mn w=1u l=0.1u ad=0.2p as=0.2p pd=2.4u ps=2.4u\nmp{n} {o} {i} s s mp w=2u l=0.1u ad=0.4p as=0.4p pd=4.4u ps=4.4u\n", ".model mn nmos level=54 version=4.8.2 toxe=1.8n vth0=0.35 u0=0.045\n.model mp pmos level=54 version=4.8.2 toxe=1.8n vth0=-0.35 u0=0.01"),
    "gummel_poon.stage": stage(3, 0.5, 0.9, "1k", "q1 d g 0 m", ".model m npn(is=1e-16 bf=100 rb=100 re=1 rc=20 cje=0.1p cjc=0.1p tf=10p tr=1n vaf=50 ikf=10m kf=1e-14 af=1)"),
    "gummel_poon.mirror": driven("vd s 0 3\nvin in 0 dc 2 ac 1 pulse(1 3 0.2n 0.05n 0.05n 1n 2.5n)\nr1 in b 1k\nq1 b b 0 m\nq2 d b 0 m 2\nr2 s d 500\n.model m npn(is=1e-16 bf=100 cje=0.1p cjc=0.1p tf=10p)", dict(SMALL, dc=".dc vin 0 3 .1")),
    "jfet.stage": stage(5, -2, 0, "1k", "j1 d g 0 m", ".model m njf(vto=-2 beta=1m lambda=0.02 cgs=0.2p cgd=0.1p rd=5 rs=5 kf=1e-16)"),
    "jfet2.stage": stage(5, -2, 0, "1k", "j1 d g 0 m", ".model m njf(level=2 vto=-2 beta=1m lambda=0.02 cgs=0.2p cgd=0.1p)"),
    "mes.stage": stage(3, -2, 0, "1k", "z1 d g 0 m", ".model m nmf(vto=-2 beta=1m alpha=2 cgs=0.2p cgd=0.1p rd=5 rs=5)"),
    "mesa.stage": stage(3, -2, 0, "1k", "z1 d g 0 m l=1u w=20u", ".model m nmf(level=2 rd=20 rs=20)"),
    "hfet1.stage": stage(1, 0, 0.6, "1k", "z1 d g 0 m l=1u w=20u", ".model m nmf(level=5)"),
    "hfet2.stage": stage(1, 0, 0.6, "1k", "z1 d g 0 m l=1u w=20u", ".model m nmf(level=6)"),
    "vdmos.stage": stage(12, 0, 5, "100", "m1 d g 0 m", ".model m vdmos(vto=2 kp=5 rd=0.05 rs=0.02 rg=5 cgdmin=5p cgdmax=50p cgs=50p cjo=50p is=1e-12 rb=0.1)"),
    "bsource.shaper": driven("vin a 0 dc .3 ac 1 sin(0 1 500meg)\nr1 a b 1k\nc1 b 0 .2p\nb1 c 0 v=tanh(3*v(b))+0.1*v(a)*v(b)\nr2 c 0 1k\nb2 0 d i=1m*v(c)^2\nr3 d 0 1k\nc2 d 0 c='1p*(1+0.1*v(d))'", dict(SMALL, dc=".dc vin -1 1 .1")),
    "asmesd_dio.clamp": driven("vin a 0 dc .7 ac 1 pulse(-1 1 0.2n 0.05n 0.05n 1n 2.5n)\nr1 a b 1k\nn1 b 0 t m\n.model m asmesd_dio", dict(SMALL, dc=".dc vin -1 1 .1")),
}


def plots(path):
    """The plots of a binary raw file: (names, points a row, values)."""
    found = []
    with open(path, "rb") as file:
        while line := file.readline():
            if line.startswith(b"Flags:"):
                pair = 2 if b"complex" in line else 1
            elif line.startswith(b"No. Variables:"):
                count = int(line.split(b":")[1])
            elif line.startswith(b"No. Points:"):
                rows = int(line.split(b":")[1])
            elif line.startswith(b"Variables:"):
                names = [(line.split(b":", 1)[1].split() or file.readline().split())[1:3]] + [file.readline().split()[1:3] for _ in range(count - 1)]
            elif line.startswith(b"Binary:"):
                values = array.array("d", file.read(8 * pair * count * rows))
                found.append(([n[0].decode() for n in names], [n[1].decode() for n in names], pair, values))
    return found


def run(program, deck, out, threads):
    for name in [out] if os.path.exists(out) else []:
        os.remove(name)
    done = subprocess.run([program, deck, f"out={out}", "format=raw", f"threads={threads}"], capture_output=True, text=True, timeout=300)
    said = next((line for line in done.stderr.splitlines() if "error" in line or "refus" in line or "stopped" in line), done.stderr.strip().splitlines()[0] if done.stderr.strip() else "")
    return done.returncode, said, open(out, "rb").read() if os.path.exists(out) else b""


def off(kind, a, b):
    """How many tenths of Newton's tolerance `b` is from `a`."""
    floor = 1e-6 if kind.startswith("volt") else 1e-12 if kind.startswith("curr") else 0
    room = 1e-3 * max(abs(a), abs(b)) + floor
    return 0 if a == b else float("inf") if room == 0 or b != b or a != a else 10 * abs(b - a) / room


def compare(one, two):
    """The verdict on two raw files whose bytes differ."""
    worst, steps = (0, ""), 0
    if len(one) != len(two):
        return "far", float("inf"), f"{len(one)} plots and {len(two)}", 0
    for (names, kinds, pair, a), (others, _, _, b) in zip(one, two):
        if names != others:
            return "far", float("inf"), "other columns: " + " ".join(sorted(set(names) ^ set(others)))[:120], 0
        stride = pair * len(names)
        rows, own = len(a) // stride, len(b) // stride
        moved = names[0] == "time" and list(a[::stride]) != list(b[::stride])
        if rows != own and not moved:
            return "far", float("inf"), f"{rows} rows and {own}", 0
        steps = max(steps, abs(own / rows - 1), key=abs) if moved else steps
        times = b[::stride] if moved else None
        for column in range(1, len(names)):
            # Of a small signal the pair together, beside the column's own size where it is small at a point.
            size = max((abs(v) for v in a[column * pair::stride]), default=0)
            for row in range(rows):
                if moved:
                    at = min(max(bisect.bisect_left(times, a[row * stride]), 1), own - 1)
                    t0, t1 = times[at - 1], times[at]
                    share = (a[row * stride] - t0) / (t1 - t0)
                    value = [(1 - share) * b[(at - 1) * stride + column] + share * b[at * stride + column]]
                else:
                    value = b[row * stride + column * pair:][:pair]
                given = a[row * stride + column * pair:][:pair]
                if pair == 2:
                    given, value = [abs(complex(*given))], [abs(complex(*value) - complex(*given)) + abs(complex(*given))]
                far = off(kinds[column], given[0], value[0])
                if far > worst[0]:
                    worst = far, f"{names[column]} at {names[0]}={a[row * stride]:.6g}: {given[0]:.10g} and {value[0]:.10g} (largest {size:.4g})"
    return ("steps" if steps else "near" if worst[0] <= 1 else "far"), worst[0], worst[1], steps


def written(into):
    """The decks of `CIRCUITS`, written."""
    for name, (text, analyses) in CIRCUITS.items():
        for analysis, line in analyses.items():
            stem = f"{name}.{analysis}"
            deck = os.path.join(into, stem + ".cir")
            with open(deck, "w") as file:
                file.write(f"{stem}\n{text}{line}\n.end\n")
            yield deck


def main():
    words = sys.argv[1:]
    threads = [1, 8]
    for word in [w for w in words if w.startswith("threads=")]:
        threads = [int(n) for n in word[8:].split(",")]
        words.remove(word)
    listed = next((word[6:] for word in words if word.startswith("decks=")), None)
    first, second, into, *parts = [word for word in words if not word.startswith("decks=")]
    os.makedirs(into, exist_ok=True)
    bad = 0
    for deck in open(listed).read().splitlines() if listed else written(into):
        stem = os.path.basename(deck).rsplit(".", 1)[0]
        if not parts or any(part in deck for part in parts):
            answers = [[run(program, deck, os.path.join(into, f"{stem}.{which}.raw"), n) for n in threads] for which, program in (("a", first), ("b", second))]
            torn = [which for which, runs in zip(("VerA's", "the other's"), answers) if any(one[2] != runs[0][2] for one in runs)]
            (code_a, said_a, bytes_a), (code_b, said_b, bytes_b) = answers[0][0], answers[1][0]
            if code_a or code_b:
                verdict = f"failed both: {said_a[:150]}" if code_a and code_b else f"failed {'VerA' if code_a else 'the other'}: {(said_a or said_b)[:200]}"
                bad += bool(code_b and not code_a)
            elif bytes_a == bytes_b:
                verdict = "same"
            else:
                a, b = (plots(os.path.join(into, f"{stem}.{which}.raw")) for which in "ab")
                word, far, where, steps = compare(a, b)
                verdict = f"{word} {far:.3g} {steps:+.2%} {where}"
                bad += word == "far" or abs(steps) > 0.02
            if torn:
                verdict += f"; {' and '.join(torn)} differ with the threads"
                bad += 1
            print(deck if listed else stem, verdict, flush=True)
            for name in (os.path.join(into, f"{stem}.{which}.raw") for which in "ab"):
                if os.path.exists(name):
                    os.remove(name)
    sys.exit(bad > 0)


main()
