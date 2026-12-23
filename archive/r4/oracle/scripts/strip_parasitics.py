#!/usr/bin/env python3
"""Turn a gen.py post-layout deck into its pre-layout twin.

Same cells, same transistor instances, same sources, same .tran card.
Every extracted R and C line is dropped; every pin node `<net>_<k>` is merged
back to `<net>`; rail mesh nodes vd<r>_<c> -> vdd and vs<r>_<c> -> 0.

usage: strip_parasitics.py IN.sp OUT.sp
"""
import re
import sys

RAIL_VD = re.compile(r"^vd\d+_\d+$")
RAIL_VS = re.compile(r"^vs\d+_\d+$")
PIN = re.compile(r"^(.*)_\d+$")


def node(n):
    if RAIL_VD.match(n):
        return "vdd"
    if RAIL_VS.match(n):
        return "0"
    m = PIN.match(n)
    return m.group(1) if m else n


def main(src, dst):
    out = []
    in_sub = False
    nt = 0
    for line in open(src):
        s = line.rstrip("\n")
        low = s.lower()
        if low.startswith(".subckt"):
            in_sub = True
        if in_sub or low.startswith(".model") or low.startswith("+"):
            out.append(s)
            if low.startswith(".ends"):
                in_sub = False
            continue
        if s.startswith("*"):
            out.append(s.replace("postlayout", "prelayout (parasitics stripped)"))
            continue
        c = s[:1]
        if c in "RC":
            continue                      # extracted parasitics and rails
        if c == "X":
            f = s.split()
            out.append(" ".join([f[0]] + [node(p) for p in f[1:-1]] + [f[-1]]))
            continue
        if c == "V":
            f = s.split(None, 3)
            out.append(" ".join([f[0], node(f[1]), node(f[2]), f[3]]))
            continue
        if low.startswith(".save"):
            f = s.split()
            names = []
            for v in f[1:]:
                n = "v(" + node(v[2:-1]) + ")"
                if n not in names:
                    names.append(n)
            out.append(".save " + " ".join(names))
            continue
        out.append(s)                     # .nodeset, .tran, .end, Vdd
    open(dst, "w").write("\n".join(out) + "\n")
    nx = sum(1 for l in out if l.startswith("X"))
    print(f"{dst}: {nx} cell instances, {len(out)} lines")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
