#!/usr/bin/env python3
"""A transistor whose bulk is wired to its source: what is left of the straight-line BSIM4 when vb = vs is known?

    tied.py <kernel file of VerA> <out.zig>      writes `tied` (any drain voltage) and `forward` (vds >= 0 in the card's sense)

Reads the kernel's `transient` body as the list of single assignments it is, puts vb = vs in, folds what becomes zero, moves
what then depends on the card alone into the table, and drops every operation no wanted output needs. Wanted: the two
currents, the three charges and the slopes d and g of the rows d and g; the bulk's own row and column, and the bulk's
slopes, end in a supply. The counts are the result: the kernel it writes was never run."""
import collections, re, sys

text = open(sys.argv[1]).read()
count = int(re.search(r"constant_count = (\d+)", text)[1])
body = text[text.index("pub noinline fn transient"):text.index("pub noinline fn static")]
lines = [l.strip() for l in body.split("\n")]
ops, stores = [], []
for l in lines:
    m = re.match(r"const (\w+)(?:: L\.(\w))? = (.*);$", l)
    if m: ops.append((m[1], m[2] or "V", m[3])); continue
    m = re.match(r"L\.store\(out\[(\d+)\], i, (.*)\);$", l)
    if m: stores.append((int(m[1]), m[2]))
WANTED = {"f_d": 0, "f_b": 1, "g_dd": 2, "g_dg": 3, "q_d": 7, "q_g": 8, "q_b": 9, "c_dd": 10, "c_dg": 11, "c_gd": 13, "c_gg": 14}

def split(args):
    out, depth, at = [], 0, 0
    for j, ch in enumerate(args):
        depth += (ch == "(") - (ch == ")")
        if ch == "," and depth == 0: out.append(args[at:j].strip()); at = j + 1
    return out + [args[at:].strip()]

def specialise(forward):
    known = {}                                               # name -> literal text, or ("k", index) in the grown table
    grown, setup, kept = [], [], []                          # names of new constants, their scalar code, the operations left
    zero = {"0x0.0p0", "0.0", "-0x0.0p0"}
    def atom(a):
        """An operand: a literal, a table entry, a value; a minus sign stays outside."""
        a = a.strip()
        sign = ""
        if a.startswith("-") and not re.match(r"-0x|-\d", a): sign, a = "-", a[1:]
        m = re.fullmatch(r"L\.con\((.*)\)", a)
        if m:
            t = re.fullmatch(r"k\[(\d+)\]", m[1])
            return sign, (("k", int(t[1])) if t else m[1])
        return sign, known.get(a, a)
    is_constant = lambda v: isinstance(v, tuple) or bool(re.fullmatch(r"-?0x[0-9a-fp.+-]+|-?[\d.]+|true|false", v))
    def show(v, scalar=False):
        s, v = v
        if isinstance(v, tuple): return s + (f"k[{v[1]}]" if scalar else f"L.con(k[{v[1]}])")
        if is_constant(v) and v not in ("true", "false"): return s + (v if scalar else f"L.con({v})")
        return s + v
    number = lambda v: not isinstance(v[1], tuple) and is_constant(v[1])
    is_zero = lambda v: v[1] in zero
    is_one = lambda v: v[0] == "" and v[1] in ("0x1p0", "1.0")
    for name, kind, e in ops:
        def alias(v):
            if v[0] == "": known[name] = v[1]
            elif is_constant(v[1]): emit([v], lambda a: a[0])
            else: kept.append((name, kind, show(v), [v[1]]))
        def emit(args, form):
            """Keep the operation, or, when it depends on the card alone, move it into the table."""
            if all(is_constant(a[1]) for a in args) and kind == "V":
                index = count + len(grown); grown.append(name)
                setup.append((index, form([show(a, True) for a in args]).replace("L.", "S.")))
                known[name] = ("k", index)
            else: kept.append((name, kind, form([show(a) for a in args]), [a[1] for a in args if not is_constant(a[1])]))
        if name == "x3": known["x3"] = "x2"; continue
        if forward and e.startswith("L.con(0x0.0p0) <= ") and name == "v6": known[name] = "true"; continue
        if e.startswith("L.load(") or name == "taint": kept.append((name, kind, e if name != "taint" else "(x0 - x0) + (x1 - x1) + (x2 - x2)", re.findall(r"\bx[012]\b", e) if name == "taint" else [])); continue
        call = re.fullmatch(r"(L\.\w+|@sqrt)\((.*)\)", e)
        binary = re.fullmatch(r"(-?\w+|L\.con\([^()]*\)) (\+|-|\*|/|<=|<|==) (-?\w+|L\.con\([^()]*\))", e)
        if binary:
            a, o, b = atom(binary[1]), binary[2], atom(binary[3])
            nil = ("", "0x0.0p0")
            if o == "-" and a == b: alias(nil)
            elif o == "*" and (is_zero(a) or is_zero(b)): alias(nil)
            elif o == "/" and is_zero(a): alias(nil)
            elif o == "+" and is_zero(a): alias(b)
            elif o in "+-" and is_zero(b): alias(a)
            elif o == "-" and is_zero(a): alias(("-" if b[0] == "" else "", b[1]))
            elif o == "*" and is_one(a): alias(b)
            elif o == "*" and is_one(b): alias(a)
            elif o in ("<", "<=", "==") and number(a) and number(b):
                x, y = (float.fromhex(v[1]) * (-1 if v[0] else 1) for v in (a, b)); known[name] = "true" if {"<": x < y, "<=": x <= y, "==": x == y}[o] else "false"
            else: emit([a, b], lambda s, o=o: f"{s[0]} {o} {s[1]}")
        elif call and call[1] == "L.pick":
            c, a, b = (atom(t) for t in split(call[2]))
            if c[1] == "true": alias(a)
            elif c[1] == "false": alias(b)
            elif a == b: alias(a)
            else: emit([c, a, b], lambda s: f"L.pick({s[0]}, {s[1]}, {s[2]})")
        elif call and call[1] == "L.fma":
            a, b, c = (atom(t) for t in split(call[2]))
            if is_zero(a) or is_zero(b): alias(c)
            elif is_zero(c): emit([a, b], lambda s: f"{s[0]} * {s[1]}")
            else: emit([a, b, c], lambda s: f"L.fma({s[0]}, {s[1]}, {s[2]})")
        elif call and call[1] in ("L.both", "L.invert"):
            v = [atom(t) for t in split(call[2])]
            if call[1] == "L.invert": known[name] = {"true": "false", "false": "true"}[v[0][1]] if v[0][1] in ("true", "false") else name
            elif "false" in (v[0][1], v[1][1]): known[name] = "false"
            elif v[0][1] == "true": alias(v[1])
            elif v[1][1] == "true": alias(v[0])
            if known.get(name) in (None, name): known.pop(name, None); kept.append((name, kind, f"{call[1]}({', '.join(show(a) for a in v)})", [a[1] for a in v]))
        elif call: emit([atom(call[2])], lambda s, f=call[1]: f"{f}({s[0]})")
        else: alias(atom(e)) if re.fullmatch(r"-?\w+", e) else sys.exit(f"cannot read: {name} = {e}")
    # The outputs that are wanted, and only what they need.
    out, need = [], {"m", "taint"}
    for index, e in stores:
        if index not in WANTED.values(): continue
        m = re.fullmatch(r"L\.fma\(m, (\w+), taint\)|m \* (\w+)", e)
        v = ("", known.get(m[1] or m[2], m[1] or m[2]))
        out.append((index, f"L.fma(m, {show(v)}, taint)" if m[1] else f"m * {show(v)}"))
        need.add(v[1])
    used = []
    for name, kind, e, args in reversed(kept):
        if name in need: used.append((name, kind, e)); need.update(args)
    used.reverse()
    read = {int(i) for _, _, e in used for i in re.findall(r"k\[(\d+)\]", e)} | {int(i) for _, e in out for i in re.findall(r"k\[(\d+)\]", e)}
    return used, out, grown, setup, read

def tally(assignments):
    t = collections.Counter()
    for _, _, e in assignments:
        t["exp, log"] += "L.exp" in e or "L.log" in e
        t["divide, root"] += " / " in e or "@sqrt" in e
        t["load"] += "L.load" in e
        t["other"] += not re.search(r"L\.exp|L\.log| / |@sqrt|L\.load", e)
    return dict(t, all=len(assignments))

made = {"tied": specialise(False), "forward": specialise(True)}
print("the kernel as it is:", tally(ops), "constants", count, "outputs", len(stores))
with open(sys.argv[2], "w") as f:
    f.write(text[:text.index("pub fn Kernel(")])
    grown = 0
    for name, (used, out, new, setup, read) in made.items():
        print(f"{name}:", tally(used), "constants read", len(read), "outputs", len(out))
        f.write(f"\npub const {name}_count = {count + len(new)};\n/// Fills the table's new entries from the first {count}.\npub fn {name}_setup(k: *[{name}_count]f64) void {{\n    @setEvalBranchQuota(1_000_000);\n    @setFloatMode(.strict);\n")
        f.write("    const S = struct { inline fn pick(c: bool, a: f64, b: f64) f64 { return if (c) a else b; } inline fn fma(a: f64, b: f64, c: f64) f64 { return @mulAdd(f64, a, b, c); } fn exp(x: f64) f64 { return One.exp(@splat(x))[0]; } fn log(x: f64) f64 { return One.log(@splat(x))[0]; } };\n    _ = &S.pick;\n    _ = &S.fma;\n    _ = &S.exp;\n    _ = &S.log;\n")
        for index, e in setup: f.write(f"    k[{index}] = {e};\n")
        f.write("}\n")
        f.write(f"pub fn {name}(comptime W: usize) type {{\n    return struct {{\n        const L = contract.Straight(W);\n        pub noinline fn transient(k: *const [{name}_count]f64, in: [*]const [*]const f64, out: [*]const [*]f64, i: usize) void {{\n            @setEvalBranchQuota(1_000_000);\n            @setFloatMode(.strict);\n")
        for n_, kind, e in used: f.write(f"            const {n_}{'' if n_ == 'taint' else ': L.' + kind} = {e};\n")
        for index, e in out: f.write(f"            L.store(out[{index}], i, {e});\n")
        f.write("        }\n    };\n}\n")
