"""sky.py <deck of logic, as research/vs-ngspice writes logic_1k and logic_10k> <out> <kind>: the deck with SkyWater's tt cards at 1.8 V; kind same, wide (every width its own by 2%) or area (the areas too)"""
import os, random, re, sys
W = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "models", "cards", "")
def card(f, name):
    l = re.search(r'\.line = "([^"]*)"', open(W + f).read())[1]; w = l.split()
    return ".model " + name + " " + " ".join(re.sub(r"^tnoimod=.*", "tnoimod=0", x) for x in w[2:] if not re.match(r"(l|w)(min|max)=", x))
src, out, kind = sys.argv[1:]; r = random.Random(7); one = lambda x: x * (1 + (r.uniform(-.02, .02) if kind != "same" else 0)); area = lambda x: x * (1 + (r.uniform(-.02, .02) if kind == "area" else 0))
o = []
for l in open(src):
    k = l.split()
    if l.lower().startswith(".model nch"): l = card("sky130_nfet_01v8.zon", "nch") + "\n"
    elif l.lower().startswith(".model pch"): l = card("sky130_pfet_01v8.zon", "pch") + "\n"
    elif l[0] == "m":
        w = 1e-6 if k[5] == "nch" else 2e-6; v = one(w)
        l = " ".join(k[:6]) + f" w={v:.6g} l=1.5e-07 ad={area(w*.265e-6):.6g} as={area(w*.265e-6):.6g} pd={area(2*w+.53e-6):.6g} ps={area(2*w+.53e-6):.6g} nrd=0 nrs=0\n"
    elif l[0] == "v": l = re.sub(r"\b1\.2\b", "1.8", l)
    o.append(l)
open(out, "w").writelines(o)
