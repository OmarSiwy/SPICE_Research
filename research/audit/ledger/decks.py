"""The ledger's decks that are one thought repeated: `made(name)` gives the text. What stands in `ledger/` was written by hand."""
import math
import os
import random
import re


def each(count, line, first=1):
    return "".join(line(k) for k in range(first, count + 1))


def poles():
    return ("Two resonators at the end of a line of 300 sections: its poles, from the sparse factor\nv1 in 0 dc 0 ac 1\nr0 in 1 50\n"
            + each(300, lambda k: f"r{k} {k} {k + 1} {10 + k % 7}\nc{k} {k + 1} 0 {1 + k % 5}p\n")
            + "l1 301 302 1n\nc901 302 0 2p\nr901 302 0 1k\nl2 150 303 3n\nc902 303 0 1p\nr902 303 0 2k\n.op\n.pz in 0 302 0 vol pz\n.end\n")


def measured():
    return ("Many measurements, expressions and a spectrum on one long wave\nv1 a 0 sin(0 1 10meg)\nv2 b 0 sin(0 0.3 37meg)\nr1 a c 1k\nr2 b c 2k\nc1 c 0 1p\nr3 c d 1k\nc2 d 0 2p\n.tran 0.05n 20u\n"
            ".print tran v(c) v(d) par('v(c)*v(d)+0.5*v(a)') par('abs(v(c))-v(d)^2')\n.fft v(c) np=65536 window=hann\n.four 1meg v(c)\n"
            + each(40, lambda k: f".meas tran c{k} when v(c)={0.01 * k:.2f} cross={3 * k}\n.meas tran a{k} avg par('v(c)*{k}+v(d)') from={k * 0.2}u to={k * 0.4}u\n"
                                 f".meas tran m{k} max v(d) from={k * 0.1}u to={k * 0.3}u\n") + ".end\n")


def columns():
    forms = ("when v(b)=0.4 cross=last", "when v(a)=v(b) fall=last", "trig v(a) val=0.5 rise=3 targ v(b) val=0.5 rise=last", "find v(a) when v(b)=0.3 rise=last", "avg v(b)", "max v(a)", "min_at v(b)", "rms v(b)", "integ v(a)", "deriv v(b) at=0.7m")
    return ("Fifty measurements of plain columns on one long wave\nv1 in 0 pulse(0 1 1u 0.3u 0.3u 4u 10u)\nr1 in a 1k\nc1 a 0 1n\nr2 a b 2k\nc2 b 0 0.5n\n.tran 10n 1m 0 10n\n"
            + each(50, lambda k: f".meas tran m{k} {forms[k % 10]}\n") + ".end\n")


def cards():
    return ("Four hundred transistors of as many sizes, by formulas, in calls of calls\n.param base=1u step=1n lmin=0.18u wide='base*(1+0.1*sin(3))' slow='1/(1+exp(-2))'\n"
            ".model nch nmos level=1 vto='0.45*slow/0.880797' kp=200u lambda=0.1 gamma=0.4 phi=0.8 tox=4n cgso=0.3n cgdo=0.3n\n.subckt unit d g s w=1u m=1\n"
            ".param half='w/2+step*sqrt(4)' area='half*0.25u'\nmn d g s 0 nch w='half*2' l='lmin*(1+0.01*m)' ad='area' as='area'\nb1 d 0 i='1n*v(d)*v(g)*{slow}+1p*tanh(v(d)/{wide*1meg})'\n.ends\nvdd vdd 0 1.8\nvg g 0 0.8\n"
            + each(400, lambda k: f"x{k} d{k} g 0 unit w='wide+{k}*step' m={k % 9 + 1}\nr{k} vdd d{k} '10k/(1+{k}/400)'\n") + ".dc vg 0 1.8 0.02\n.print dc v(d1) v(d400) i(vdd)\n.end\n")


def coils():
    return ("Three thousand coils in a row, behind sources in a row\nv0 a0 0 dc 1 ac 1\n" + each(1000, lambda k: f"v{k} a{k} a{k - 1} dc 0\n")
            + each(3000, lambda k: f"l{k} {'a1000' if k == 1 else f'b{k - 1}'} b{k} 1n\n") + "r1 b3000 0 50\nc1 b1500 0 1p\n.op\n.print op v(b3000)\n.end\n")


def names():
    return ("Three hundred cards whose model names what no engine has\n.model nch nmos level=1 vto=0.45 kp=200u lambda=0.1 tox=4n nosuch=1 noreither=2\nvdd vdd 0 1.8\nvg g 0 0.9\n"
            + each(300, lambda k: f"m{k} d{k} g 0 0 nch w={1 + k / 300:.4f}u l=0.18u\nr{k} vdd d{k} 10k\n") + ".op\n.end\n")


def found():
    return ("A long wave read at given times\nv1 a 0 sin(0 1 10meg)\nr1 a c 1k\nc1 c 0 1p\n.tran 0.05n 20u\n"
            + each(100, lambda k: f".meas tran f{k} find v(c) at={0.19 * k:.2f}u\n.meas tran g{k} find par('v(c)*{k}') when v(a)={0.01 * k % 1:.2f} rise={k}\n") + ".end\n")


def vias():
    return ("Two rails of two thousand pieces, joined at every piece by a source of 0 V, as a power grid's vias are\nvdd a0 0 dc 1.8\n"
            + each(2000, lambda k: f"ra{k} a{k - 1} a{k} 0.1\nrb{k} b{k - 1} b{k} 0.2\nv{k} a{k} b{k} dc 0\n") + "rb0 b0 0 1meg\n"
            + "".join(f"i{k} b{k} 0 dc 1u\n" for k in range(1, 2001, 2)) + ".op\n.print op v(b2000) i(vdd)\n.end\n")


def switches():
    return ("Four hundred switches that turn at their own moments: every level is watched at every step\n.model sw1 sw vt=0.5 vh=0.05 ron=1k roff=1meg\nv1 c 0 sin(0.5 0.6 5meg)\nvdd vdd 0 1\n"
            + each(400, lambda k: f"rd{k} c g{k} {1 + k % 7}k\ncg{k} g{k} 0 {1 + k % 5}p\ns{k} vdd o{k} g{k} 0 sw1\nro{k} o{k} 0 10k\nco{k} o{k} 0 0.1p\n") + ".tran 1n 1u\n.print tran v(o1) v(o400)\n.end\n")


def lines():
    return ("A line without loss and two that lose, each at its own ends: 200 delays, so what is older than the longest is forgotten many times\nv1 s 0 pulse(0 1 1n 0.1n 0.1n 5n 13n)\n"
            "r1 s a 50\nt1 a 0 b 0 z0=50 td=1n\nr2 b 0 75\nc2 b 0 1p\n.model trace ltra r=20 l=300n c=120p len=0.3\nr3 s c 50\no1 c 0 d 0 trace\nr4 d 0 60\n"
            ".model cable txl r=40 l=250n c=100p length=0.5\nr5 s e 30\ny1 e 0 f 0 cable\nr6 f 0 1k\nc6 f 0 0.5p\n.tran 20p 500n\n.print tran v(b) v(d) v(f)\n.end\n")


def network():
    places = [(x, y, z) for x in range(8) for y in range(8) for z in range(8)]
    node = lambda x, y, z: f"n{x}{y}{z}"
    return ("A cube of 512 nodes and a coil that start from given volts: it fills in, so it has a held factor\nv1 s 0 pulse(1 0 1n 0.1n 0.1n 3n 8n)\nl1 s n000 2n\n"
            + "".join(f"c{x}{y}{z} {node(x, y, z)} 0 {20 + (x * y + z) % 9}f\n"
                      + "".join(f"r{way}{x}{y}{z} {node(x, y, z)} {node(*to)} {90 + (x + 2 * y + 3 * z) % 7}\n" for way, to in (("x", (x + 1, y, z)), ("y", (x, y + 1, z)), ("z", (x, y, z + 1))) if max(to) < 8)
                      for x, y, z in places)
            + "rload n777 0 1k\n.ic v(s)=1 " + " ".join(f"v({node(*at)})=0.8" for at in places[::4]) + "\n.tran 20p 20n uic\n.print tran v(n000) v(n777)\n.end\n")


def coupled():
    side = 60
    mesh = "".join((f"ra{i}_{j} n{i}_{j} n{i + 1}_{j} 10\n" if i + 1 < side else "") + (f"rb{i}_{j} n{i}_{j} n{i}_{j + 1} 10\n" if j + 1 < side else "") + f"c{i}_{j} n{i}_{j} 0 1f\n"
                   for i in range(side) for j in range(side))
    pairs = "".join(f"rl{p} n{(7 * p + 3) % side}_{(11 * p + 5) % side} p{p} 50\nl{2 * p} p{p} 0 1n\nl{2 * p + 1} q{p} 0 2n\nrq{p} q{p} 0 50\nk{p} l{2 * p} l{2 * p + 1} 0.8\n" for p in range(15))
    return "Thirty coils in pairs, at fifteen nodes of a mesh\nv1 s 0 pulse(0 1 0.1n 0.1n 0.1n 2n 5n)\nrs s n0_0 5\n" + mesh + pairs + ".save v(n59_59) v(q0)\n.tran 20p 1n\n.end\n"


def saved():
    return ("Three thousand nodes, each saved by a card of its own, and three hundred values inside diodes\n.model dm d is=1e-14\nv1 n0 0 1\n" + each(3000, lambda k: f"r{k} n{k - 1} n{k} 10\n.save v(n{k})\n")
            + each(300, lambda k: f"d{k} n{10 * k} 0 dm\n.save @d{k}[vd]\n") + ".save i(v1)\n.op\n.end\n")


def unlike():
    """A width a transistor, and an area, a formula or a gain an element: what compares the cards with one another, or walks over all of them once a card, shows here."""
    own = random.Random(1)
    size = lambda x: f"{x * own.uniform(.98, 1.02):.6g}"
    return ("Two thousand transistors and as many other elements, no two with one card\n.model n nmos level=54 toxe=1.8e-9 vth0=0.3 u0=300 rdsw=200\n.model q npn is=1e-16 bf=100 rb=50 rc=20 re=2 cje=10f cjc=10f tf=10p\nvdd v 0 1.2\n"
            "vin in 0 0.6 ac 1 pulse(0.5 0.8 0.1n 50p 50p 0.9n 2n)\n"
            + each(2000, lambda k: f"m{k} o{k} {'in' if k % 40 == 1 else f'o{k - 1}'} 0 0 n w={size(1)}u l=0.1u\nr{k} v o{k} 5k\nc{k} o{k} 0 5f\n")
            + each(500, lambda k: f"q{k} t{k} o{k} 0 q area={size(1)}\nrt{k} v t{k} 20k\ng{k} 0 p{k} o{k} 0 {size(1)}m\nvs{k} p{k} s{k} 0\nrs{k} s{k} 0 1k\nh{k} h{k} 0 vs{k} {size(900)}\nrh{k} h{k} 0 1k\n"
                                  f"b{k} b{k} 0 i={size(1)}m*tanh(v(o{k}))\nrb{k} b{k} 0 1k\n") + ".tran 10p 0.2n\n.noise v(o1) vin dec 1 1meg 10meg\n.print tran v(o2000) v(b500)\n.end\n")


def plain():
    return "Twenty megabytes of plain elements: read and built, not run\n" + each(400_000, lambda k: f"r{k} n{k} n{k + 1} {1 + k % 97}.{k % 10}k\nc{k} n{k + 1} 0 {k % 89 + 1}f\n") + "v1 n1 0 1\n.op\n.end\n"


def called():
    return ("One body called ten thousand times, with values of its own: the other way through the reader\n.subckt cell a b g w=1 c=1f\n.param half='w/2'\n"
            + each(12, lambda k: f"r{k} {'a' if k == 1 else f'm{k - 1}'} {'b' if k == 12 else f'm{k}'} '{k}k*half'\nc{k} {'b' if k == 12 else f'm{k}'} g 'c*{k}'\n") + ".ends\n"
            + each(10_000, lambda k: f"x{k} p{k} p{k + 1} 0 cell w={1 + k % 50} c={1 + k % 7}f\n") + "v1 p1 0 1\n.op\n.end\n")

CARDS = {
    "mos1": ("card n mos1 {n} geometry l=1e-06 w=2e-06 parameters type=1 vto=0.5 kp=2e-4 lambda=0.02", "card p mos1 {n} geometry l=1e-06 w=4e-06 parameters type=-1 vto=-0.5 kp=1e-4 lambda=0.02"),
    "bsim4": ("card n bsim4va {n} geometry l=1e-07 w=4e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06 parameters type=1 toxe=1.8e-09 toxm=1.8e-09 toxp=1.5e-09 vth0=0.3 k1=0.5 k2=-0.1",
              "card p bsim4va {n} geometry l=1e-07 w=8e-07 ad=1e-13 as=1e-13 pd=1.3e-06 ps=1.3e-06 parameters type=-1 toxe=1.8e-09 toxm=1.8e-09 toxp=1.5e-09 vth0=-0.35 k1=0.5 k2=-0.1")}


def places(shape, a):
    if shape == "cube": return [(x, y, z) for x in range(a) for y in range(a) for z in range(a)]
    if shape == "strip": return [(x, y, 0) for x in range(a) for y in range(8)]
    return [(x, y, 0) for x in range(a) for y in range(a)]


def supply_mesh(shape, a, cell, analysis, every=1, seed=0):
    """Two nets, a supply's and ground's, of 1 ohm a step, fed at the corners and every 16 nodes; at each `every`-th node an inverter between them, its input the output of the one before, 40 in a row."""
    r = random.Random(1000 * seed + a); at = places(shape, a); have = set(at); name = lambda n, p: f"{n}{p[0]}_{p[1]}_{p[2]}"; volts = 1.2
    N = ["vs"] + [name(k, p) for k in "gh" for p in at]; E = [f"vdc vs 0 {volts}"]; X = []
    for p in at:
        for d in ((1, 0, 0), (0, 1, 0), (0, 0, 1)):
            q = tuple(i + j for i, j in zip(p, d))
            if q in have: E += [f"r {name(k, p)} {name(k, q)} {r.uniform(.5, 2):.3f}" for k in "gh"]
        if all(i % 16 == 0 for i in p): E += [f"r vs {name('g', p)} 0.05", f"r {name('h', p)} 0 0.05"]
    cells = at[::every]
    for k, p in enumerate(cells):
        out = f"o{k}"; N.append(out); gate = f"o{k - 1}" if k % 40 else ("vs" if k // 40 % 2 else "0")
        X += [f"m n {out} {gate} {name('h', p)} 0", f"m p {out} {gate} {name('g', p)} vs"]
        # A wire to the neighbour row, as a layout has: it ties the cells together, or their part of the matrix is a chain.
        if k >= 40: E.append(f"r {out} o{k - 40} 200000")
    asked = "op" if analysis == "op" else f"dc 0 {volts * .8:.4g} {volts * 1.1:.4g} {volts * .3 / (int(analysis[2:]) - 1):.6g}"
    seen = [name("g", p) for p in r.sample(at, min(20, len(at)))] + [name("h", p) for p in r.sample(at, min(20, len(at)))] + [f"o{k}" for k in r.sample(range(len(cells)), min(20, len(cells)))]
    return "\n".join([f"node {n}" for n in N] + [c.format(n=len(cells)) for c in CARDS[cell]] + E + X + [asked, "watch " + " ".join(seen), ""])



def unlike_kit(count=1200):
    """Inverters of SkyWater's transistors, which have nodes inside them, each of its own width, in chains of six behind one edge."""
    def card(name, kind):
        text = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "models", "cards", f"sky130_{kind}_01v8.zon"), encoding="utf-8").read()
        words = re.search(r'\.line = "([^"]*)"', text)[1].split()[2:]
        return f".model {name} " + " ".join("tnoimod=0" if w.startswith("tnoimod=") else w for w in words if not re.match("[lw](min|max)=", w)) + "\n"

    def transistor(name, gate, rail, k, width):  # with its ends: without them no kernel serves the card
        return f"m{name}{k} o{k} {gate} {rail} {rail} {name} w={width:.5f}u l=0.15u ad={0.265 * width:.5f}p as={0.265 * width:.5f}p pd={2 * width + 0.53:.5f}u ps={2 * width + 0.53:.5f}u nrd=0 nrs=0\n"
    rows = [f"{2 * count} of SkyWater's transistors, a size each\n", card("n", "nfet"), card("p", "pfet"), "vdd v 0 1.8\nvin in 0 pulse(0 1.8 10p 10p 10p 1n)\n"]
    for k in range(count):
        gate = "in" if k % 6 == 0 else f"o{k - 1}"
        rows += [transistor("n", gate, "0", k, 0.8 + k * 1e-5), transistor("p", gate, "v", k, 1.6 + k * 1e-5), f"c{k} o{k} 0 2f\n"]
    return "".join(rows) + ".tran 2p 0.15n\n.save v(o5)\n.end\n"


def finfets(unlike=False):
    """1,000 of ASAP7's in chains of 125 stages; `unlike`: each with its own fins and threshold, as a run with mismatch has them."""
    kit = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "..", "tests", "fixtures", "frontend", "asap7_rvt.pm")).read()
    own = lambda k, kind: f"nfin={3 + 0.7 * math.sin(k * kind):.4f} delvtrand={0.01 * math.cos(3 * k * kind):.5f}" if unlike else "nfin=3"
    return ("* FinFETs\n.option fold=0\n" + kit + "vdd vdd 0 0.7\nvin n0 0 pulse(0 0.7 50p 20p 20p 400p 1n)\n"
            + each(500, lambda k: "".join(f"m{sign}{k} n{k} n{0 if k % 125 == 1 else k - 1} {rail} {rail} {sign}mos_rvt l=20n {own(k, kind)}\n" for sign, rail, kind in (("n", "0", 1), ("p", "vdd", 2))) + f"c{k} n{k} 0 0.5f\n")
            + ".tran 5p 1n\n.save v(n1) v(n63) v(n125) v(n500)\n.end\n")


def finfets_unlike():
    return finfets(True)


MADE = {f"{one.__name__}.cir": one for one in (poles, measured, columns, cards, coils, names, found, vias, switches, lines, network, coupled, plain, called, saved, unlike, unlike_kit, finfets, finfets_unlike)}
MADE |= {"mesh_sweep_cube.txt": lambda: supply_mesh("cube", 8, "bsim4", "dc21"), "mesh_sweep_flat.txt": lambda: supply_mesh("flat", 48, "bsim4", "dc21")}
