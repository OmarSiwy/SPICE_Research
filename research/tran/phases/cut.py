#!/usr/bin/env python3
"""Cuts the `transient` body of a kernel that VerA wrote into pieces that run one after the other over a pack of transistors.
    cut.py <kernel.zig> <pieces.zig> <count>...     writes a namespace `p<count>` for each count; prints what lives across each cut
The body is straight-line and every value is written once, so any cut keeps the operations and their order, and with them the bits.
A cut is taken where few values live, near an equal share of the work. The inputs are read again in every piece; an output is
stored as soon as it is made; a condition crosses a cut as one or zero."""
import re
import sys

NAME = re.compile(r"\b(v\d+|taint)\b")
WEIGHT = (("L.exp(", 34), ("L.log(", 44), ("@sqrt", 4), ("1.0) / ", 3))  # instructions, roughly; any other statement is one


def body(path):
    """The statements of `transient`: (the value's name or None, its type, the text), in order, and the count of constants."""
    text = open(path).read()
    count = int(re.search(r"constant_count = (\d+)", text)[1])
    at = text.index("pub noinline fn transient(")
    lines = text[at: text.index("\n        }", at)].split("\n")[1:]
    found = []
    for line in lines:
        line = line.strip()
        m = re.match(r"const (v\d+): L\.([VM]) = (.*);$", line)
        if m:
            found.append((m[1], m[2], m[3]))
        elif line.startswith("L.store("):
            found.append((None, "V", line))
        elif line.startswith("const taint"):
            found.append(("taint", "V", line.split(" = ", 1)[1].rstrip(";")))
        else:
            assert line.startswith(("const x", "const m ", "@set")) or not line, line
    return found, count


def early(statements):
    """Every store right behind the last value it reads."""
    place = {name: i for i, (name, _, _) in enumerate(statements) if name}
    order = [(i, 0, s) for i, s in enumerate(statements) if s[0]]
    order += [(max((place[n] for n in NAME.findall(s[2])), default=0), 1, s) for s in statements if not s[0]]
    return [s for _, _, s in sorted(order, key=lambda o: o[:2])]


def weight(text):
    return next((w for key, w in WEIGHT if key in text), 1)


def cuts(statements, pieces):
    """Where to cut, and what lives there: least values within a tenth of the work around each equal share."""
    last = {}
    for i, (_, _, text) in enumerate(statements):
        for n in NAME.findall(text):
            last[n] = i
    live, across, total, done = set(), [], 0, []
    for i, (name, _, text) in enumerate(statements):
        across.append(frozenset(live))  # before statement i
        done.append(total)
        total += weight(text)
        live = {n for n in live if last[n] > i}
        if name and last.get(name, -1) > i:
            live.add(name)
    chosen = []
    for p in range(1, pieces):
        want, room = total * p / pieces, total / pieces * 0.25
        near = [i for i in range(len(statements)) if abs(done[i] - want) <= room]
        chosen.append(min(near, key=lambda i: (len(across[i]), abs(done[i] - want))))
    return chosen, across


def written(statements, count, pieces):
    kinds = {name: kind for name, kind, _ in statements if name}
    chosen, across = cuts(statements, pieces)
    print(pieces, "pieces, values across each cut:", [len(across[c]) for c in chosen], file=sys.stderr)
    edges = [0, *chosen, len(statements)]
    slots, free, high = {}, [], 0
    out = [f"pub const p{pieces} = struct {{", f"    pub const pieces = {pieces};"]
    for p in range(pieces):
        mine = statements[edges[p]: edges[p + 1]]
        text = " ".join(t for _, _, t in mine)
        into = across[edges[p]] if p else frozenset()
        leaves = across[edges[p + 1]] if p + 1 < pieces else frozenset()
        head = [f"            const {x} = L.load(in[{i}], i);" for i, x in enumerate(("x0", "x1", "x2", "x3", "m")) if re.search(rf"\b{x}\b", text)]
        for n in sorted(into):
            if not re.search(rf"\b{n}\b", text):
                continue
            read = f"@as(L.V, held[{slots[n]}][i - from ..][0..W].*)"
            head.append(f"            const {n}: L.{kinds[n]} = " + (read if kinds[n] == "V" else read + " != @as(L.V, @splat(0))") + ";")
        # A value that ends here gives its place back only behind the piece, since the next transistors still read it.
        for n in sorted(leaves - into):
            if free:
                slots[n] = free.pop()
            else:
                slots[n], high = high, high + 1
        tail = [f"            held[{slots[n]}][i - from ..][0..W].* = " + (n if kinds[n] == "V" else f"@select(f64, {n}, @as(L.V, @splat(1)), @as(L.V, @splat(0)))") + ";" for n in sorted(leaves - into)]
        free += [slots[n] for n in into - leaves]
        out.append(f"    pub noinline fn piece{p}(comptime W: usize, comptime wide: bool, k: Constants(W, wide), in: [*]const [*]const f64, out: [*]const [*]f64, held: [*][pack]f64, from: usize, end: usize) void {{")
        out += ["        @setEvalBranchQuota(1_000_000);", "        @setFloatMode(.strict);", "        const L = Straight(W, wide);", "        _ = .{ &k, &in, &out, &held };", "        var i: usize = from;", "        while (i < end) : (i += W) {"]
        out += head
        for name, kind, t in mine:
            t = re.sub(r"L\.con\(k\[(\d+)\]\)", r"L.card(k, \1)", t)
            out.append("            " + (f"const {name}: L.{kind} = {t};" if name else t))
        out += tail + ["        }", "    }"]
    out += [f"    pub const slots = {max(high, 1)};", "};", ""]
    return "\n".join(out)


def main():
    statements, count = body(sys.argv[1])
    statements = early(statements)
    literals = sorted({t for _, _, s in statements for t in re.findall(r"L\.con\((-?0x[0-9a-fp.+-]+|-?[0-9.]+)\)", s)})
    with open(sys.argv[2], "w") as f:
        print("//! Written by cut.py from a kernel of VerA's; see there.", file=f)
        print('const lanes = @import("lanes.zig");\nconst Straight = lanes.Straight;\nconst Constants = lanes.Constants;\npub const pack = 64;', file=f)
        print(f"pub const constant_count = {count};\n", file=f)
        print("pub const literals = [_]f64{ " + ", ".join(literals) + " };\n", file=f)
        for pieces in map(int, sys.argv[3:]):
            print(written(statements, count, pieces), file=f)


main()
