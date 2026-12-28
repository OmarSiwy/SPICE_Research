"""The conformance suite's clock tree of about 1,000 devices (tests/netlist/sized/tran_clock_tree_1000.sp) as the core's description, for front.py.

    python3 clocktree.py > decks/clocktree.txt
    python3 clocktree.py unlike > decks/clocktree_unlike.txt      every width off by up to 2%, a card a transistor
"""
import random
import sys

UNLIKE, draw = sys.argv[1:] == ["unlike"], random.Random(7)
CARDS = {
    "p": "w=2e-6 l=1e-7", "n": "w=1e-6 l=1e-7",
    "of p": "type=-1.0 toxe=2.3e-9 vth0=-0.33 k1=0.36 k2=-0.0186 u0=0.0095 vsat=0.9e5 ndep=2.3e17 xj=70e-9 voff=-0.09 nfactor=1.4 eta0=0.03 cgso=0.25e-9 cgdo=0.25e-9",
    "of n": "type=1.0 toxe=2.2e-9 vth0=0.32 k1=0.35 k2=-0.0186 u0=0.028 vsat=1.1e5 ndep=2.5e17 xj=60e-9 voff=-0.09 nfactor=1.3 eta0=0.03 cgso=0.25e-9 cgdo=0.25e-9",
}
nodes, lines, stages, own = ["v", "in"], [], 0, []


def node(name=None):
    nodes.append(name or f"n{len(nodes)}")
    return nodes[-1]


def inverter(i, o):
    global stages
    stages += 1
    p, n = "p", "n"
    if UNLIKE:
        p, n = f"p{stages}", f"n{stages}"
        for name, kind, width in ((p, "p", 2e-6), (n, "n", 1e-6)):
            own.append(f"card {name} bsim4va 1 geometry w={width * (1 + draw.uniform(-.02, .02)):.6g} l=1e-7 parameters {CARDS['of ' + kind]}")
    lines.extend([f"m {p} {o} {i} v v", f"m {n} {o} {i} 0 0"])


def tree(level, i, o):
    if level == 0:
        inverter(i, o)
        lines.append(f"c {o} 0 5e-15")
        return
    m, w = node(), node()
    inverter(i, m)
    lines.extend([f"r {m} {w} 100", f"c {w} 0 20e-15"])
    for k in range(10):
        tree(level - 1, w, o if k == 9 else node())


for k in (1, 2, 3):
    tree(2, "in", node(f"out{k}"))
cards = own or [f"card {t} bsim4va {stages} geometry {CARDS[t]} parameters {CARDS['of ' + t]}" for t in "pn"]
print("\n".join([f"node {n}" for n in nodes] + cards + ["vdc v 0 1.1", "vpulse in 0 0 1.1 1e-10 5e-11 5e-11 9.5e-10 2e-9"] + lines + ["tran 1e-11 2.4e-9", "watch out1 out3 n3 n4 n5 n6"]))
