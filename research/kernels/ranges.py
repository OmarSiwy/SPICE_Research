#!/usr/bin/env python3
"""The ranges `models/bsim4va.va` declares against what Berkeley's C model does with the same parameter, read from ngspice's source:
which values `b4check.c` calls fatal, which `b4mpar.c` takes for another unit, and which selectors the port has. Every other bound is
this file's own and refuses cards that ngspice runs.

    python3 -I ranges.py <model.va> <ngspice>/src/spicelib/devices/bsim4            the list, a parameter a line
    python3 -I ranges.py <model.va> <ngspice>/.../bsim4 write                       and the model's ranges rewritten, no other line

A range sees the card's own number. Where C tests the value after binning, the bound is the same thing for a card without binning
coefficients of that parameter; one with them may be refused here and run there, and says so by name. Not bounded, `LIFTED`, is what real
cards show to be tested otherwise. Verilog-A could make a bound depend on the coefficients; VerA takes such a range and never asks it."""
import os, re, sys

MODEL, FOLDER = sys.argv[1:3]
source = {name: open(os.path.join(FOLDER, name), errors="replace").read() for name in ("b4.c", "b4mpar.c", "b4check.c")}
source["b4check.c"] = re.sub(r"/\*.*?\*/", " ", source["b4check.c"], flags=re.S)

# keyword -> id -> field of the C model
ids = dict(re.findall(r'IOPR?\(\s*"(\w+)"\s*,\s*(BSIM4_(?:MOD_)?\w+)', source["b4.c"]))
fields = dict(re.findall(r"case\s+(BSIM4_MOD_\w+)\s*:\s*mod->BSIM4(\w+)\s*=", source["b4mpar.c"]))
known = {word.lower() for word in ids} | {"minsd", "type"}
field_of = {word.lower(): fields[i] for word, i in ids.items() if i in fields}
converted = {f: float(limit) for f, limit in re.findall(r"if \(mod->BSIM4(\w+) > ([\d.eE+]+)\)\s*mod->BSIM4\1 \*= 1\.0e-6", source["b4mpar.c"])}

# `if (<owner>->BSIM4<field> <op> <number>) { ... Fatal_Flag = 1;`: the test's own block alone
fatal, derived = {}, set()
LIFTED = {**dict.fromkeys(("pclm", "dsub", "drout", "delta"), "not bounded: SkyWater's cards give it under C's bound and binning lifts it"),
          **dict.fromkeys(("nigc", "nigbinv", "nigbacc", "pigcd", "poxedge"), "not bounded: C asks only where a gate current is on; 221 cards give nigc = 0 without one")}
for indent, owner, field, op, number, block in re.findall(r"^([ \t]*\{?[ \t]*)if\s*\(\s*(model|pParam|here)->BSIM4(\w+)\s*(<=|<|>)\s*([-\d.eE+]+)\s*\)\s*\{(.*?)\n\s*\}", source["b4check.c"], re.S | re.M):
    if "Fatal_Flag = 1" not in block:
        continue
    if owner == "pParam":
        derived.add(field)
    if field not in LIFTED:
        fatal.setdefault(field, []).append((op, float(number)))

# What the port lacks or cannot do itself, so that a card must not pass: said here, one by one.
KEPT = {
    "tnoimod": ("cc", "0", "1", "2, the correlated thermal noise, is in C and not in the port"),
    "type": ("cc", "-1", "1", "the polarity, which C takes from the word nmos or pmos"),
    "l": ("oz", "", "", "a size"), "w": ("oz", "", "", "a size"),
    "nf": ("co", "1", "inf", "fatal under 1"),
    "tnom": ("cc", "-200.0", "300.0", "a temperature in degrees Celsius"),
}

lines, report, integers = open(MODEL).read().split("\n"), [], 0
for at, line in enumerate(lines):
    m = re.match(r"(\s*`)([MI])P([IR])(cc|oo|co|oc|cz|oz|sw|ty|nb)(\(\s*)(\w+)(\s*,)([^,]*(?:\([^)]*\))?[^,]*),(\s*\"[^\"]*\"\s*),(.*?)(\"(?:[^\"\\]|\\.)*\"\s*\).*)$", line)
    if not m:
        continue
    head, scope, kind, macro, open_, name, comma, default, unit, bounds, rest = m.groups()
    old = [b.strip() for b in bounds.split(",") if b.strip()]
    was = {"cz": "[0:inf)", "oz": "(0:inf)", "nb": "free", "sw": "[0:1]", "ty": "+-1"}.get(macro) or f"{'[' if macro[0] == 'c' else '('}{old[0]}:{old[1]}{']' if macro[1] == 'c' else ')'}"
    if name.lower() not in known:
        report.append(f"{name:10} {was:18} {'as it was':14} the port's own, no parameter of C")
        continue
    field = field_of.get(name.lower(), name.lower())
    tests, why = fatal.get(field, []), []
    low = max(((n, op) for op, n in tests if op in ("<", "<=")), default=None)
    high = min((n for op, n in tests if op == ">"), default=None)
    if tests: why.append("fatal in b4check.c" + (", there after binning" if field in derived else ""))
    if field in LIFTED: why.append(LIFTED[field])
    if field in converted and name.lower() in ("ndep", "nsd", "ngate"):
        high = converted[field]; why.append("above it C takes the value per cubic metre, the port does not")
    if name.lower() in KEPT:
        new, a, b, reason = KEPT[name.lower()]; why = [reason]
    elif low is None and high is None:
        new, a, b = "nb", "", ""; why = why or ["free in C"]
    elif high is None and low[0] == 0:
        new, a, b = ("cz" if low[1] == "<" else "oz"), "", ""
    else:
        new, a, b = ("c" if low is not None and low[1] == "<" else "o") + ("c" if high is not None else "o"), repr(low[0]) if low else "-inf", repr(high) if high is not None else "inf"
    now = {"cz": "[0:inf)", "oz": "(0:inf)", "nb": "free"}.get(new) or f"{'[' if new[0] == 'c' else '('}{a}:{b}{']' if new[1] == 'c' else ')'}"
    if was != now or tests or field in derived:
        report.append(f"{name:10} {was:18} {now:14} {'; '.join(why)}")
    if new != macro:
        lines[at] = f"{head}{scope}P{kind}{new}{open_}{name}{comma}{default},{unit},{(a + ' ,' + b + ' ,') if a else ''}{rest}"
    elif a and [float(x) if x != "inf" else x for x in old] != [float(x) if x != "inf" else x for x in (a, b)]:
        lines[at] = f"{head}{scope}P{kind}{new}{open_}{name}{comma}{default},{unit},{a} ,{b} ,{rest}"
print("\n".join(report))
unread = sorted(f for f in set(fatal) | derived if f not in {field_of.get(r.split()[0].lower(), r.split()[0].lower()) for r in report})
print("fatal in C and no parameter of the port's card:", ", ".join(unread) or "none")
if sys.argv[3:] == ["write"]:
    open(MODEL, "w").write("\n".join(lines))
