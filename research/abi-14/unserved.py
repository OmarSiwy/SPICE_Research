#!/usr/bin/env python3
"""Drawn transients of BSIM4 and BSIM3 transistors whose cards no kernel serves, run by two programs: the steps of each, and the volts between them.

    python3 -I research/abi-14/unserved.py <circuit-spice> <the other's> <folder for the decks>

What the corpus, the coverage decks and `judge.py` hold of it is 4 transients in 326, in none of which the charge that was wrong bounded the step: on 31 December 2026 a text's
BSIM4 or BSIM3 without a kernel had its step bounded by the source's charge in place of the drain's, and all 326 were the same. Here 19 of 120 took other steps and 34 stood over 0.1 mV off, one by 0.37 V at an edge. Six kinds of circuit, ten of
each and model: chains, pass gates, a NAND, a follower, a cascode, a charge pump. Ends with 1 where a deck takes other steps or stands 0.1 mV apart.
"""
import concurrent.futures
import os
import random
import re
import subprocess
import sys
from array import array

first, second, into = sys.argv[1:4]
r = random.Random(15)
B4 = '.model n nmos level=14 version=4.8 toxe=2n vth0=0.35 u0=0.03 vsat=1e5 cgso=0.25n cgdo=0.25n rdsmod=1 rsh=5 {x}\n.model p pmos level=14 version=4.8 toxe=2n vth0=-0.35 u0=0.01 vsat=1e5 cgso=0.25n cgdo=0.25n rdsmod=1 rsh=5 {x}\n'
B3 = '.model n nmos level=8 version=3.3 tox=4n vth0=0.4 u0=400 cgso=0.3n cgdo=0.3n cj=1m cjsw=0.2n\n.model p pmos level=8 version=3.3 tox=4n vth0=-0.42 u0=130 cgso=0.3n cgdo=0.3n cj=1m cjsw=0.2n\n'
def fet(m,k,d,g,s,b,t,w,l,area): return f'm{k} {d} {g} {s} {b} {t} w={w:.3g}u l={l:.3g}u'+(f' ad={w*0.4:.3g}p as={w*0.4:.3g}p pd={2*w+0.8:.3g}u ps={2*w+0.8:.3g}u' if area else '')+(' nrd=1 nrs=1' if m=='b4' and area else '')+'\n'
def circuit(kind,m,k):
    vdd=1.2 if m=='b4' else 2.5; l=0.1 if m=='b4' else 0.25; area=m=='b3' and r.random()<.7
    f=lambda i,d,g,s,b,t,w: fet(m,i,d,g,s,b,t,w*r.uniform(.7,1.6),l*r.choice([1,1,2,5]),area)
    t=f'{kind} {m} {k}\n'+(B4.format(x='') if m=='b4' else B3)+f'vdd vdd 0 {vdd}\n'
    edge=10**r.uniform(-11.3,-9.3); T=10**r.uniform(-9,-7.7); pulse=f'pulse(0 {vdd} {T*.1:.3g} {edge:.3g} {edge:.3g} {T*.4:.3g} {T:.3g})'; end=2*T
    cl=lambda n:f'c{n} {n} 0 {10**r.uniform(0,2):.3g}f\n'
    if kind=='chain':
        t+=f'vi a0 0 {pulse}\n'
        for i in range(r.randint(3,7)): t+=f(f'n{i}',f'a{i+1}',f'a{i}','0','0','n',1)+f(f'p{i}',f'a{i+1}',f'a{i}','vdd','vdd','p',2)+cl(f'a{i+1}')
    if kind=='pass':
        t+=f'vi a 0 {pulse}\nvg g 0 {vdd}\nr1 a b 1k\n'+f(1,'b','g','c','0','n',2)+cl('c')+f(2,'c','g','d','0','n',2)+cl('d')
    if kind=='nand':
        t+=f'va a 0 {pulse}\nvb b 0 {vdd}\n'+f(1,'o','a','m','0','n',2)+f(2,'m','b','0','0','n',2)+f(3,'o','a','vdd','vdd','p',2)+f(4,'o','b','vdd','vdd','p',2)+cl('o')
    if kind=='source':
        t+=f'vi a 0 {pulse}\n'+f(1,'vdd','a','o','0','n',5)+f'r1 o 0 {10**r.uniform(3,4.5):.3g}\n'+cl('o')
    if kind=='casc':
        t+=f'vi a 0 {vdd*.45} sin({vdd*.45} {vdd*.2} {1/T:.4g})\nvb b 0 {vdd*.8}\nr1 vdd o 5k\n'+f(1,'o','b','m','0','n',3)+f(2,'m','a','0','0','n',3)+cl('o')
    if kind=='charge':
        t+=f'vi a 0 {pulse}\n'+f(1,'a','a','b','0','n',3)+cl('b')+f'c9 b k 20f\nvk k 0 pulse(0 {vdd} 0 {edge:.3g} {edge:.3g} {T*.2:.3g} {T*.4:.3g})\n'+f(2,'b','b','c','0','n',3)+cl('c')
    return t+f'.tran {end/200:.3g} {end:.3g}\n.end\n'


def run(program, deck, tag):
    raw = f"{deck}.{tag}.raw"
    done = subprocess.run([program, deck, "out=" + raw, "format=raw", "threads=1"], capture_output=True, text=True)
    if done.returncode:
        sys.exit(f"{deck}: {done.stdout[-300:]}{done.stderr[-300:]}")
    head, _, data = open(raw, "rb").read().partition(b"Binary:\n")
    head = head.decode()
    os.remove(raw)
    points, width = (int(re.search(rf"No\. {word}: *(\d+)", head)[1]) for word in ("Points", "Variables"))
    names = [line.split()[1].lower() for line in head.split("Variables:\n")[1].strip().split("\n")]
    return points, width, names, array("d", data[: 8 * points * width])


def apart(a, b):
    """The largest volts between the points of `a` and the lines through those of `b`."""
    points, width, names, x = a
    many, _, _, y = b
    columns, k, far = [i for i, name in enumerate(names) if name.startswith("v(")], 0, 0.0
    for p in range(points):
        t = x[p * width]
        while k + 2 < many and y[(k + 1) * width] < t:
            k += 1
        t0, t1 = y[k * width], y[(k + 1) * width]
        w = (t - t0) / (t1 - t0) if t1 > t0 else 0
        far = max([far, *(abs(x[p * width + c] - (y[k * width + c] + w * (y[(k + 1) * width + c] - y[k * width + c]))) for c in columns)])
    return far


def one(deck):
    a, b = run(first, deck, "a"), run(second, deck, "b")
    return deck, a[0], b[0], apart(b, a)


os.makedirs(into, exist_ok=True)
decks = []
for m in ("b4", "b3"):
    for kind in ("chain", "pass", "nand", "source", "casc", "charge"):
        for k in range(10):
            decks.append(f"{into}/{m}-{kind}{k}.cir")
            open(decks[-1], "w").write(circuit(kind, m, k))
with concurrent.futures.ThreadPoolExecutor(8) as pool:
    found = list(pool.map(one, decks))
wrong = [one for one in found if one[1] != one[2] or one[3] > 1e-4]
for deck, a, b, far in wrong:
    print(f"{os.path.basename(deck)}: {a} and {b} points, {1e3 * far:.3f} mV apart")
print(f"{len(found)} decks, {len(wrong)} not the same, at most {1e3 * max(one[3] for one in found):.4f} mV apart")
sys.exit(bool(wrong))
