#!/usr/bin/env python3
"""Circuits drawn around a reference node that a source holds with what little is left of large currents: does Newton take the point it stands on, and no point that is none?

Usage: python3 -I drawn.py <circuit-spice before> <circuit-spice after> <ngspice> [<how many of each, 600>]
Ends with the number of answers that break a line: a circuit without a point that is told one, an operating point farther than a thousandth of its tolerance
from the same at tight tolerances, or a run that `abstol=1e-9` finds and the second program does not.

- `points`: three gain stages about the reference `r`, fed back; up to some 1e6 A go from `h` through a divider back to `r`.
- `runs`: a limiter that takes the difference of two volts that are almost one, on a node without a capacitor; a large capacitor behind it, all about `mid`.
  Nothing moves: what a run shows beside its operating point is rounding.
- `none`: the first with an element that has no point, by hand: more current than it can carry, v = 1 + v^2, a current that is never zero, a conductance that is
  always zero. Counted where neither `abstol=1e-9` nor ngspice finds one either.
On 61622f92 and 0de7f16a, 26 December 2026: DECISIONS SC18."""
import collections
import concurrent.futures
import os
import random
import re
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "frontend"))
from corpus import plots_of  # noqa: E402

BROKEN = ("TOLD A POINT", "NOT FOUND")
LOOSE, TIGHT = ".options abstol=1e-9\n", ".options reltol=1e-9 vntol=1e-12 abstol=1e-9\n"


def loop(draw):
    pick = lambda *values: draw.choice(values)
    return f"""vi ip 0 {draw.uniform(.05, .5):.3f}
eref r 0 z 0 1
rz z 0 1k
g1 r a ip in {pick(1, 10, 119)}m
ra a r {pick(1, 10, 100)}k
g2 r b a r {pick(1, 33, 100)}u
rb b r {pick(10, 100, 1000)}meg
e3 h r b r {pick(10, 100, 1000)}k
r9 h m {pick(1, 10)}
r10 m r {pick(1, 10)}u
go 0 o m r {pick(1, 2.5, 10)}m
ro o 0 1k
d1 o 0 d
d2 b r d
q1 a2 in e 0 n
re e 0 100k
ra2 a2 r 1meg
.model d d is=1e-15
.model n npn level=1 bf=1e6
rf o in 10k
rg in 0 10k
"""


def limiter(draw):
    pick = lambda *values: draw.choice(values)
    return f"""vs s mid {draw.uniform(.05, .4):.3f}
e1 mid 0 z 0 1
rz z 0 1k
r14 mid 0 1t
r1 s p 10
r3 o q 10k
r4 q mid 10k
b1 mid x i='min(max({pick(1, 10, 100)}u*(v(p)-v(q)),-1m),1m)'
r5 x mid 1meg
g0 mid c x mid {pick(1, 10)}m
r15 c mid 1meg
c3 c mid {pick(1, 10, 150)}n
g1 mid u c mid {pick(1, 10, 87)}
r6 u mid 1
c1 u w {pick(1, 16, 100)}u
r7 w u {pick(1, 10)}k
r8 w mid {pick(10, 30)}k
g3 mid y w mid {pick(1, 3.8, 10)}
r9 y mid 1
c2 v mid {pick(1, 20)}f
r10 y v {pick(1, 10)}k
g4 mid t v mid {pick(1, 10, 100)}
r11 t mid 1
r12 t o {pick(1, 10, 400)}k
r13 o mid 2k
"""


def pointless(draw, kind):
    """An element on `w` that has no point, to ground or to the reference node, where the large currents are."""
    to, amperes = draw.choice(("0", "r", "r")), draw.choice((1e-9, 1e-6, 1e-3, 1))
    return (
        f"iw {to} w {amperes:g}\nbw w {to} i='{amperes * draw.choice((.5, .9, .999)):g}*tanh(v(w,{to}))'\n",
        f"bw w {to} v='1+v(w,{to})*v(w,{to})'\nrw w {to} 1k\n",
        f"bw w {to} i='{amperes:g}*(1+v(w,{to})*v(w,{to}))'\n",
        f"iw {to} w {amperes:g}\nbw w {to} i='v(w,{to})*max(0,-1-v(a,r)*v(a,r))'\n",
        f"bw w {to} i='{amperes:g}*(exp(v(w,{to}))+1u)'\n",
    )[kind]


def run(program, deck, card, ngspice=False):
    """Whether a deck is answered, and the volts of its last point by node."""
    with tempfile.TemporaryDirectory(dir="/dev/shm") as folder:
        with open(f"{folder}/d.cir", "w") as file:
            file.write(f"drawn\n{deck}{card}.end\n")
        command = [program, "-b", "-r", f"{folder}/o", f"{folder}/d.cir"] if ngspice else [program, f"{folder}/d.cir", f"out={folder}/o", "format=raw", "threads=1"]
        try:
            told = subprocess.run(command, capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired:
            return False, {}
        said, wrote = told.stdout + told.stderr, open(f"{folder}/o", "rb").read() if os.path.exists(f"{folder}/o") else b""
    if told.returncode or not wrote or re.search("NOT COMPLETE|refused|abort|singular|too small", said):
        return False, {}
    _, columns, rows = plots_of(wrote)[-1]
    return True, {column.lower(): rows.at(len(rows) - 1, at).real for at, column in enumerate(columns) if column.lower().startswith("v(")}


def far(volts, truth):
    """The furthest node, in units of what Newton may leave of it."""
    return max(abs(volts[node] - truth[node]) / (1e-3 * max(abs(volts[node]), abs(truth[node])) + 1e-6) for node in truth if node in volts)


def judge(job):
    kind, at = job
    before, after, ngspice = sys.argv[1:4]
    draw = random.Random(at)
    if kind == "none":
        deck = loop(draw) + pointless(draw, at % 5)
        if run(before, deck, LOOSE + ".op\n")[0] or run(ngspice, deck, ".op\n", True)[0]:
            return kind, "not counted: one of the two finds a point", at, 0
        return kind, "TOLD A POINT" if run(after, deck, ".op\n")[0] else "none told", at, 0
    deck, card = (loop(draw), ".op\n") if kind == "points" else (limiter(draw), ".tran 5n 1u\n")
    (had, old), (has, new) = run(before, deck, card), run(after, deck, card)
    if not has:
        return kind, "NOT FOUND" if run(before, deck, LOOSE + card)[0] else "found by neither", at, 0
    if had and old == new:
        return kind, "as before", at, 0
    # What stands still is judged by its tight operating point.
    found, truth = run(after, deck, TIGHT + ".op\n")
    off = far(new, truth) if found else 0
    return kind, ("other digits" if had else "found now") + (" but FAR OFF" if kind == "points" and off > 1e-3 else ""), at, off


if __name__ == "__main__":
    count = int(sys.argv[4]) if len(sys.argv) > 4 else 600
    with concurrent.futures.ThreadPoolExecutor(6) as pool:
        told = list(pool.map(judge, [(kind, at) for kind in ("none", "points", "runs") for at in range(count)]))
    for (kind, what), number in sorted(collections.Counter(row[:2] for row in told).items()):
        rows = [row for row in told if row[:2] == (kind, what)]
        print(f"{kind:7} {number:5} {what}; at most {max(row[3] for row in rows):.1e} of its tolerance from a tight point; the first {[row[2] for row in rows][:5]}")
    sys.exit(min(99, sum(row[1] in BROKEN or "FAR OFF" in row[1] for row in told)))
