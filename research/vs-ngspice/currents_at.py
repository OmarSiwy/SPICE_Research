#!/usr/bin/env python3
"""ngspice's own sum of currents at an operating point somebody else found: every node is held at its volts by a source of its own, and each
source's current read. No Newton of the circuit is in it, only the inner nodes of its devices, so it judges a point that ngspice itself cannot find.
Usage: currents_at.py <ngspice> <deck.cir> <answers of vs-driver to its .op, or an ASCII raw file of ngspice's> <work folder>
A node whose source carries under abstol, 1 pA, balances. docs/DECISIONS.md C14."""
import os
import re
import subprocess
import sys


def raw(path):
    text = open(path, errors="replace").read()
    count = int(re.search(r"No. Variables: *(\d+)", text)[1])
    names = [line.split()[1].lower() for line in text.split("Variables:", 2)[2].strip().splitlines()[:count]]
    return dict(zip(names, (float(v) for v in re.findall(r"^\s*(?:\d+\s+)?([-+0-9.eE]+)\s*$", text.split("Values:", 1)[1], re.M))))


def answers(path):
    names, values = [], []
    for line in open(path):
        words = line.split()
        if words[:1] == ["columns"]:
            names = words[2:] if words[1] == "all" else words[1:]
        elif words[:1] == ["row"]:
            values = [float(w) for w in words[1:]]
    return {n.lower(): v for n, v in zip(names, values)}


def main():
    program, deck, point, folder = sys.argv[1:5]
    volts = raw(point) if open(point, errors="replace").read(5) == "Title" else answers(point)
    text = re.sub(r"(?ms)^\.control\n.*?^\.endc\n", "", open(deck).read())
    text = re.sub(r"(?im)^\.(end|options acct)\s*$\n?", "", text)
    driven = {line.split()[1].lower() for line in text.splitlines() if re.match(r"(?i)v\S+ \S+ 0 ", line)}
    nodes = [k[2:-1] for k in volts if k.startswith("v(") and k[2:-1] not in driven]
    held = "".join(f"vhold{k} {n} 0 dc {volts[f'v({n})']!r}\n" for k, n in enumerate(nodes))
    stem = os.path.join(folder, "currents_at")
    # KLU: ngspice's Sparse takes over ten minutes for some thousand sources more.
    open(stem + ".cir", "w").write(f"{text}\n{held}.options klu\n.control\nset filetype=ascii\nset numdgt=15\nsave all\nop\nwrite {stem}.raw\nquit\n.endc\n.end\n")
    if os.path.exists(stem + ".raw"):
        os.remove(stem + ".raw")
    subprocess.run([program, "-b", stem + ".cir"], capture_output=True)
    found = raw(stem + ".raw")
    missing = max(abs(found[f"v({n})"] - volts[f"v({n})"]) for n in nodes)
    assert missing < 1e-9, f"a node is {missing} V off what it was held at"
    currents = sorted(((abs(found.get(f"i(vhold{k})", found.get(f"vhold{k}#branch"))), n) for k, n in enumerate(nodes)), reverse=True)
    over = lambda limit: sum(c > limit for c, _ in currents)
    print(f"{os.path.basename(deck)}: {len(nodes)} nodes; over 1 pA {over(1e-12)}, over 1 nA {over(1e-9)}, over 1 uA {over(1e-6)}; largest {[(n, f'{c:.2g} A', round(volts[f'v({n})'], 3)) for c, n in currents[:4]]}")


if __name__ == "__main__":
    main()
