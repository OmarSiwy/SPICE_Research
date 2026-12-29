"""contract.py: a circuit without its wires. Nodes that resistors under `ohms` join become one, the first in the deck stands for them; capacitors
between two of them add up, within one they go. What is left is the circuit before layout, with the wires' whole capacitance on its nets.
    contract.py <deck> <out> [ohms=1e9]    writes it; sources, cards and the saved nodes follow"""
import re, sys
from folded import flat

SCALE = {"t": 1e12, "g": 1e9, "meg": 1e6, "k": 1e3, "m": 1e-3, "u": 1e-6, "n": 1e-9, "p": 1e-12, "f": 1e-15}
def number(text):
    """A value as decks write it: 15k, 100meg, 2u."""
    found = re.match(r"([-+0-9.]+(?:e[-+]?\d+)?)(meg|[tgkmunpf])?", text.lower())
    return float(found[1]) * SCALE.get(found[2], 1.0)

def nets(elements, ohms):
    """The node that stands for each node."""
    up = {"0": "0"}
    def root(n):
        up.setdefault(n, n)
        while up[n] != n: up[n] = up[up[n]]; n = up[n]
        return n
    fixed = {n for k, nodes, _ in elements if k[0] == "v" for n in nodes} | {"0"}
    for k, nodes, value in elements:
        a, b = root(nodes[0]), root(nodes[1])
        if k != "r" or number(value) > ohms or a == b: continue
        # A node on a source stays what it is called; two such are never one.
        if a in fixed and b in fixed: continue
        if b in fixed: a, b = b, a
        up[b] = a
    return {n: root(n) for _, nodes, _ in elements for n in nodes}

def contract(elements, ohms=1e9):
    of = nets(elements, ohms); farads, out = {}, []
    for k, nodes, value in elements:
        to = [of[n] for n in nodes]
        if k in "rc" and to[0] == to[1]: continue
        if k == "c": pair = tuple(sorted(to)); farads[pair] = farads.get(pair, 0.0) + number(value); continue
        out.append([k, to, value])
    return out + [["c", list(pair), format(f, ".12g")] for pair, f in farads.items()], of

def write(path, elements, cards, of=None):
    named = lambda card: card if of is None or not card.startswith((".save", ".ic", ".nodeset")) else re.sub(r"v\((\S+?)\)", lambda m: f"v({of.get(m[1].lower(), m[1])})", card)
    with open(path, "w") as f:
        f.write("* made by research/near\n")
        for i, (k, nodes, value) in enumerate(elements): f.write(f"{k if k[0] == 'v' else k + str(i)} {' '.join(nodes)} {value}\n")
        f.write("\n".join(named(c) for c in cards if c != ".end") + "\n.end\n")

if __name__ == "__main__":
    elements, cards = flat(sys.argv[1]); ohms = next((float(a[5:]) for a in sys.argv if a.startswith("ohms=")), 1e9)
    less, of = contract(elements, ohms)
    write(sys.argv[2], less, cards, of)
    print(f"{sys.argv[1].split('/')[-1]}: {len(of)} nodes to {len(set(of.values()))}, {len(elements)} elements to {len(less)}")
