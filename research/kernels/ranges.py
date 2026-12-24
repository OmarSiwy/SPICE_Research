#!/usr/bin/env python3
"""The ranges `models/bsim4va.va` declares against what Berkeley's C model takes, read from ngspice's source. C has no ranges: it
tests in `b4check.c`, on the number of the size at hand, on what it works out, and some only under a selector. The model file carries
those tests (`Fatal_Flag`) and the core asks it for them, so a range stays only where the file itself cannot do what C does.

    python3 -I ranges.py <model.va> <ngspice>/src/spicelib/devices/bsim4            the list, a parameter a line
    python3 -I ranges.py <model.va> <ngspice>/.../bsim4 write                       and the model's ranges rewritten, no other line
"""
import os, re, sys

MODEL, FOLDER = sys.argv[1:3]
known = {word.lower() for word in re.findall(r'IOPR?\(\s*"(\w+)"', open(os.path.join(FOLDER, "b4.c"), errors="replace").read())} | {"minsd", "type"}
# What the port lacks or cannot do itself, so that a card must not pass: said here, one by one.
KEPT = {
    "tnoimod": ("cc", "0", "1", "2, the correlated thermal noise, is in C and not in the port"),
    "type": ("cc", "-1", "1", "the polarity, which C takes from the word nmos or pmos"),
    "l": ("oz", "", "", "a size"), "w": ("oz", "", "", "a size"),
    "nf": ("co", "1", "inf", "fatal under 1 in C, and made an integer before the model tests it"),
    "tnom": ("cc", "-200.0", "300.0", "a temperature in degrees Celsius"),
}
SHOWN = {"cz": "[0:inf)", "oz": "(0:inf)", "nb": "free", "sw": "[0:1]", "ty": "+-1"}
shown = lambda macro, ends: SHOWN.get(macro) or f"{'[' if macro[0] == 'c' else '('}{ends[0]}:{ends[1]}{']' if macro[1] == 'c' else ')'}"

lines = open(MODEL).read().split("\n")
for at, line in enumerate(lines):
    m = re.match(r"(\s*`)([MI])P([IR])(cc|oo|co|oc|cz|oz|sw|ty|nb)(\(\s*)(\w+)(\s*,)([^,]*(?:\([^)]*\))?[^,]*),(\s*\"[^\"]*\"\s*),(.*?)(\"(?:[^\"\\]|\\.)*\"\s*\).*)$", line)
    if not m:
        continue
    head, scope, kind, macro, open_, name, comma, default, unit, bounds, rest = m.groups()
    old = [bound.strip() for bound in bounds.split(",") if bound.strip()]
    if name.lower() not in known:
        print(f"{name:10} {shown(macro, old):18} {'as it was':14} the port's own, no parameter of C")
        continue
    new, a, b, reason = KEPT.get(name.lower(), ("nb", "", "", "C has no range"))
    if (new, [a, b] if a else []) == (macro, old):
        continue
    print(f"{name:10} {shown(macro, old):18} {shown(new, (a, b)):14} {reason}")
    lines[at] = f"{head}{scope}P{kind}{new}{open_}{name}{comma}{default},{unit},{(a + ' ,' + b + ' ,') if a else ''}{rest}"
if sys.argv[3:] == ["write"]:
    open(MODEL, "w").write("\n".join(lines))
