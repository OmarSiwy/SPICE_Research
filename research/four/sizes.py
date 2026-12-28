"""How large the suite's circuits are, by analysis: devices after every subcircuit is written out. sizes.py <suite>/tests/netlist
Counted from the text, no simulator: .include is followed, .lib sections and loops of a script are not."""
import collections
import os
import re
import sys

ROOT = sys.argv[1]
KINDS = ("op", "dc", "ac", "tran", "noise", "sp", "hb", "pss", "pz", "tf", "sens", "four", "disto", "pac", "pnoise", "stb", "mc", "fft")


def lines(path, seen=()):
    try:
        text = open(path, errors="replace").read()
    except OSError:
        return []
    out = []
    for raw in text.split("\n")[0 if seen else 1:]:
        if raw.startswith("+") and out:
            out[-1] += " " + raw[1:]
        elif raw.strip() and raw[0] not in "*$":
            out.append(raw.strip())
    full = []
    for line in out:
        m = re.match(r"\.inc(?:lude)?\s+[\"']?([^\"'\s]+)", line, re.I)
        if m and len(seen) < 6:
            full += lines(os.path.join(os.path.dirname(path), m[1]), (*seen, path))
        else:
            full.append(line)
    return full


def count(path):
    bodies, stack, kinds, control = {"": []}, [""], set(), False
    for line in lines(path):
        low = line.lower()
        word = low.split()[0]
        if word == ".control":
            control = True
        elif word == ".endc":
            control = False
        elif word == ".subckt":
            stack.append(low.split()[1])
            bodies[stack[-1]] = []
        elif word == ".ends" and len(stack) > 1:
            stack.pop()
        elif word.lstrip(".") in KINDS and (control or word[0] == "."):
            kinds.add(word.lstrip("."))
        elif not control and word[0].isalpha():
            bodies[stack[-1]].append(low)
    known = {}

    def size(name, deep=0):
        if name in known:
            return known[name]
        total = 0
        for line in bodies[name]:
            words = re.sub(r"\s*=\s*", "=", line).split()
            if line[0] == "x" and deep < 40:
                plain = [w for w in words[1:] if "=" not in w and w != "params:"]
                sub = next((w for w in reversed(plain) if w in bodies), None)
                total += size(sub, deep + 1) if sub else 1
            else:
                total += 1
        known[name] = total
        return total

    return size(""), kinds


edges = (1, 10, 30, 100, 1000, 10_000, 10**9)
table, big, n = collections.defaultdict(collections.Counter), [], 0
for folder, _, files in os.walk(ROOT):
    for f in sorted(files):
        path = os.path.join(folder, f)
        if not f.endswith(".sp") or not os.path.exists(path[:-3] + ".expected.json"):
            continue
        total, kinds = count(path)
        n += 1
        row = sum(total >= e for e in edges[1:])
        for kind in kinds or {"(none found)"}:
            table[kind][row] += 1
        table["ALL DECKS"][row] += 1
        if total >= 100:
            big.append((total, os.path.relpath(path, ROOT), ",".join(sorted(kinds))))
print(n, "decks")
print(f"{'':14}" + "".join(f"{h:>9}" for h in ("<10", "10-29", "30-99", "100-999", "1k-10k", ">10k")))
for kind, row in sorted(table.items(), key=lambda x: -sum(x[1].values())):
    print(f"{kind:14}" + "".join(f"{row[i]:9}" for i in range(6)))
for b in sorted(big, reverse=True):
    print(*b)
