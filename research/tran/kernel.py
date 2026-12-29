#!/usr/bin/env python3
"""What a kernel that VerA wrote is made of: kernel.py <kernel.zig> [body, transient if none]
Counts by operation; what the partials cost, as the statements that no current and no charge needs; and what hangs on fewer terminals than all."""
import collections
import re
import sys

path, which = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "transient"
text = open(path).read()
at = text.index(f"pub noinline fn {which}(")
lines = [l.strip() for l in text[at: text.index("\n        }", at)].split("\n")[1:]]
NAME = re.compile(r"\b(v\d+|x\d|m|taint)\b")
made, stores = {}, {}
for l in lines:
    if m := re.match(r"const (\w+)(?:: L\.[VM])? = (.*);$", l):
        made[m[1]] = m[2]
    elif m := re.match(r"L\.store\(out\[(\d+)\], i, (.*)\);$", l):
        stores[int(m[1])] = m[2]
KINDS = (("exp", r"L\.exp\("), ("log", r"L\.log\("), ("sqrt", r"@sqrt"), ("divide", r"\) / |/ v"), ("fma", r"L\.fma\("), ("multiply", r" \* "), ("add", r" [+-] "), ("select or compare", r"pick|both|invert|<|>|=="))
kind = lambda t: next((k for k, p in KINDS if re.search(p, t)), "other")


def needed(outputs):
    seen, todo = set(), [n for o in outputs for n in NAME.findall(stores[o])]
    while todo:
        n = todo.pop()
        if n in made and n not in seen:
            seen.add(n)
            todo += NAME.findall(made[n])
    return seen


entry = lambda name: re.findall(r"\d+", re.search(rf"^pub const {name} = .*?{{(.*)}};", text, re.M)[1])
nc, ng, nq = len(entry("currents")), len(entry("conductances")) // 2, len(entry("charges"))
planes = {"currents": range(nc), "conductances": range(nc, nc + ng), "charges": range(nc + ng, nc + ng + nq), "capacitances": range(nc + ng + nq, len(stores))}
values = needed([*planes["currents"], *planes["charges"]]) if which == "transient" else needed(planes["currents"])
statements = {n for n in made if n.startswith("v")}
count = lambda names: collections.Counter(kind(made[n]) for n in names if n in statements)
print(f"{path.split('/')[-1]} {which}: {len(statements)} statements, {re.search(r'constant_count = (\d+)', text)[1]} constants of the card")
rows = {"all": statements, "currents and charges": values, "currents alone": needed(planes["currents"]), "charges alone": needed(planes["charges"]) if which == "transient" else set(), "for the partials": statements - values}
print(f"{'':24}" + "".join(f"{k:>18}" for k, _ in KINDS) + f"{'sum':>8}")
for name, names in rows.items():
    c = count(names)
    print(f"{name:24}" + "".join(f"{c[k]:18}" for k, _ in KINDS) + f"{sum(c.values()):8}")
# What each value hangs on: which of the voltages against the reference.
hangs = {}
def on(n):
    if n in hangs: return hangs[n]
    t = made.get(n)
    if t is None: return frozenset()
    s = frozenset().union(*(on(d) for d in NAME.findall(t)))
    hangs[n] = s
    return s
sys.setrecursionlimit(100000)
reference = re.search(r"reference: u8 = (\d+)", text)[1]
for n, t in made.items():
    m = re.fullmatch(rf"x(\d) - x(\d)", t)
    if m: hangs[n] = frozenset({m[1] if m[2] == reference else m[1] + m[2]})
for u in "0123": hangs[f"x{u}"] = frozenset({u})
byset = collections.Counter(); heavy = collections.Counter()
for n in statements:
    s = "".join(sorted(on(n))) or "nothing"
    byset[s] += 1
    if kind(made[n]) in ("exp", "log", "divide", "sqrt"): heavy[s] += 1
print("hangs on the voltages (0 drain, 1 gate, 3 bulk, against the source): statements, of them exp, log, divide, sqrt")
print("  ", {k: (v, heavy[k]) for k, v in byset.most_common()})
