#!/usr/bin/env python3
"""VACASK's public benchmark, the 16x16 multiplier c6288 (10,112 PSP103 transistors), flattened into our deck format (`src/description.zig`), 0xFFFF times 0xFFFF
from rest as in VACASK's own deck. Usage: c6288.py <VACASK clone> > c6288.txt, then: vs-driver c6288.txt <answers> workers=1 repeats=1 start=rest
Our PSP103 is 103.8.2 and theirs 103.4; the product and the last crossing (1,446.06 and 1,446.01 ps) agree. Nothing of the clone is copied here."""
import re
import sys

HERE = sys.argv[1] + "/benchmark/c6288/vacask/"
text = {name: open(HERE + name).read() for name in ("models.inc", "multiplier.inc", "runme.sim")}
cards = {name: re.findall(r"(\w+)\s*=\s*([-+\w.]+)", body) for name, body in re.findall(r"model (\w+) psp103va \((.*?)\)", text["models.inc"], re.S)}
cells, inside = {}, None
for line in text["multiplier.inc"].splitlines():
    line = line.split("//")[0].strip()
    head = re.match(r"subckt (\w+)\s*\((.*?)\)", line)
    part = re.match(r"(\w+)\s*\((.*?)\)\s*(\w+)\s*(.*)", line)
    if head:
        inside = cells.setdefault(head[1], (head[2].split(), []))[1]
    elif part and line != "ends":
        inside.append((part[1], part[2].split(), part[3], dict(re.findall(r"(\w+)=([-+\w.]+)", part[4]))))
drivers = re.findall(r"^\s+d[ab]\d+\s*\((\w+)\)\s+drv v0=(\S+) v1=(\S+)", text["runme.sim"], re.M)
transistors = []


def walk(cell, nets, path):
    ports, parts = cells[cell]
    local = dict(zip(ports, nets)) | {"vdd": "vdd", "vss": "0", "0": "0"}
    for name, nodes, kind, sizes in parts:
        nodes = [local.get(n, path + n) for n in nodes]
        if kind in cells:
            walk(kind, nodes, path + name + ".")
        else:
            transistors.append((kind, nodes, *(float(sizes[k].replace("u", "e-6")) for k in "wl")))


walk("c6288", re.search(r"u1 \((.*?)\) c6288", text["runme.sim"], re.S)[1].split(), "")
assert len(transistors) == 10112 and len(drivers) == 32
names = dict.fromkeys(["vdd"] + [d[0] for d in drivers] + [n for t in transistors for n in t[1] if n != "0"])
new = {n: f"n{k}" for k, n in enumerate(names)} | {"0": "0"}
lines = [f"node {new[n]}" for n in names] + [f"node s{k}" for k in range(len(drivers))]
kinds = sorted({(t[0], t[2], t[3]) for t in transistors})
for at, (kind, w, l) in enumerate(kinds):
    edge = 2 * (w + 0.5e-6)
    count = sum((t[0], t[2], t[3]) == (kind, w, l) for t in transistors)
    lines.append(f"card k{at} psp103 {count} geometry w={w} l={l} ad={w * 0.5e-6:.6g} as={w * 0.5e-6:.6g} pd={edge:.6g} ps={edge:.6g} parameters " + " ".join(f"{k}={float(v)!r}" for k, v in cards["psp103" + kind[0]]))
lines.append(f"vdc {new['vdd']} 0 1.2")
for at, (node, low, high) in enumerate(drivers):
    lines += [f"vpulse s{at} 0 {float(low) * 1.2} {float(high) * 1.2} 1e-10 1e-10 1e-10 1 2", f"r s{at} {new[node]} 1"]
lines += [f"m k{kinds.index((kind, w, l))} " + " ".join(new[n] for n in nodes) for kind, nodes, w, l in transistors]
print("\n".join(lines + ["tran 2e-12 2e-9", "watch " + " ".join(new[f"p{k}"] for k in range(32))]))
