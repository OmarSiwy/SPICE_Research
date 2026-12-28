"""quotient.py [wiped] [off=<n>] <deck>...   how small a circuit is once its equal parts are one.

A flat dump (`.txt`, src/description.zig and research/vs-ngspice/deck.zig) or a deck of the suite's sized families (`.sp`) in; a line a
deck out: nodes and elements, the classes of each that partition refinement leaves, its rounds, and the transistors in both.
Two nodes stay in one class while each sees the same elements, of equal value, at the same terminals, whose other nodes are pairwise in one
class (the coarsest equitable partition). Then the equal nodes have equal volts at every time if they begin so, and the circuit with one
element a class, its multiplier the class's size, has the same solution: every node equation is the full one times the class's size.
`wiped` forgets every value but the model's kind, so it says what the wiring alone would allow. `off=n` puts n of the capacitors 1 fF off.
In a dump a node's `start` or `nodeset` volts are part of its first colour. """
import sys, time, zlib, random
import numpy as np

SYMMETRIC = {"r", "c"}
M64 = (1 << 64) - 1

def mix(x):
    x = x.astype(np.uint64, copy=True)
    x ^= x >> np.uint64(30); x *= np.uint64(0xbf58476d1ce4e5b9); x ^= x >> np.uint64(27); x *= np.uint64(0x94d049bb133111eb); x ^= x >> np.uint64(31)
    return x

def seed(text):
    return (zlib.crc32(text.encode()) | zlib.adler32(text.encode()) << 32) & M64

def dump(path):
    """Elements as (kind, terminals, value text) and the nodes' first volts, of a flat dump."""
    out, cards, start = [], {}, {}
    for line in open(path):
        head, _, rest = line.partition(" "); f = rest.split()
        if head == "card":
            # Its name and its count are no part of what it is.
            cards[f[0]] = f[1] + " " + " ".join(f[3:])
        elif head in ("r", "c", "l"): out.append((head, f[:2], f[2]))
        elif head[0] == "v" and head != "v": out.append((head, f[:2], " ".join(f[2:])))
        elif head == "m": out.append(("m", f[1:5], cards[f[0]] + " " + (f[5] if len(f) > 5 else "1")))
        elif head == "x": out.append(("x " + cards[f[0]].split()[0], f[2:], cards[f[0]] + " " + f[1]))
        elif head == "toggle": out.append((head, f, ""))
        elif head in ("start", "nodeset"): start[f[0]] = start.get(f[0], "") + head + f[1]
    return out, start

def suite(path):
    """The same of a deck with nested subcircuits without parameters, `m r c l v` elements alone."""
    subs, top, into = {}, [], None
    for line in open(path):
        f = line.split()
        if not f or line[0] == "*": continue
        if f[0] == ".subckt": into = subs[f[1]] = (f[2:], [])
        elif f[0] == ".ends": into = None
        elif line[0] != ".": (into[1] if into else top).append(f)
    out = []
    def walk(lines, names, prefix):
        name = lambda n: names.get(n) or (n if n == "0" else prefix + n)
        for f in lines:
            k = f[0][0]
            if k == "x":
                ports, body = subs[f[-1]]
                walk(body, dict(zip(ports, map(name, f[1:-1]))), prefix + f[0] + ".")
            elif k == "m": out.append(("m", [name(n) for n in f[1:5]], " ".join(f[5:])))
            elif k in "rclv": out.append((k, [name(n) for n in f[1:3]], " ".join(f[3:])))
            else: raise SystemExit("not read: " + " ".join(f))
    walk(top, {}, "")
    return out, {}

def refine(elements, start, wiped):
    """The classes: (nodes, colour of each node, colour of each element, rounds, seconds)."""
    ids = {"0": 0}
    kinds, types, ends, table = [], [], [], {}
    for kind, terminals, value in elements:
        types.append(table.setdefault(kind if wiped else kind + " " + value, len(table)))
        kinds.append(kind)
        ends.append([ids.setdefault(t, len(ids)) for t in terminals])
    began = time.perf_counter()
    n = len(ids)
    salt = mix(np.array([seed(t) + 7 for t in table], dtype=np.uint64)) if table else np.zeros(0, np.uint64)
    colour = np.ones(n, np.uint64)
    colour[0] = 2
    if not wiped:
        for node, volts in start.items():
            if node in ids: colour[ids[node]] = seed(volts)
    colour = mix(colour)
    # A node that a source holds against ground is known: its colour is the source's waveform, whatever hangs on it, for its own equation only says the source's current.
    held = np.zeros(n, bool); held[0] = True
    for kind, type_, to in zip(kinds, types, ends):
        if kind[0] == "v" and 0 in to and to[0] != to[1]:
            node = max(to); held[node] = True; colour[node] = mix(salt[type_:type_ + 1] + np.uint64(to[0] == 0))[0]
    # Elements of one count of terminals together.
    groups = []
    symmetric = np.array([k in SYMMETRIC for k in kinds])
    count = np.array([len(e) for e in ends])
    for k in np.unique(count):
        for s in (True, False):
            which = np.flatnonzero((count == k) & (symmetric == s))
            if len(which): groups.append((which, s, np.array([ends[i] for i in which], np.int64), salt[np.array(types)[which]]))
    element = np.zeros(len(ends), np.uint64)
    classes, rounds = len(np.unique(colour)), 0
    old = np.seterr(over="ignore")
    while True:
        rounds += 1
        seen = np.zeros(n, np.uint64)
        for which, s, to, kind in groups:
            h = kind.copy()
            if s: h += mix(colour[to[:, 0]] + np.uint64(11)) + mix(colour[to[:, 1]] + np.uint64(11))
            else:
                for j in range(to.shape[1]): h = mix(h + colour[to[:, j]] * np.uint64(2 * j + 3))
            h = mix(h); element[which] = h
            for j in range(to.shape[1]):
                np.add.at(seen, to[:, j], mix(h + np.uint64(0 if s else j + 1)))
        new = mix(colour * np.uint64(3) + mix(seen))
        new[held] = colour[held]
        now = len(np.unique(new))
        if now == classes: break
        colour, classes = new, now
    np.seterr(**old)
    return n, colour, element, rounds, time.perf_counter() - began, kinds

def main():
    wiped = "wiped" in sys.argv; off = next((int(a[4:]) for a in sys.argv if a.startswith("off=")), 0)
    print(f"{'deck':34} {'nodes':>8} {'classes':>8} {'elements':>9} {'classes':>8} {'transistors':>11} {'classes':>8} {'fewer':>7} {'merged':>7} {'rounds':>6} {'s':>6}")
    for path in [a for a in sys.argv[1:] if a != "wiped" and not a.startswith("off=")]:
        elements, start = (suite if path.endswith(".sp") else dump)(path)
        if off:
            at = [i for i, e in enumerate(elements) if e[0] == "c"]
            for i in random.Random(1).sample(at, off): elements[i] = (*elements[i][:2], elements[i][2] + " off")
        n, colour, element, rounds, seconds, kinds = refine(elements, start, wiped)
        mos = np.array([k[0] == "m" or k[0] == "x" and k.split()[-1] not in ("diode", "resistor") for k in kinds])
        t, c = int(mos.sum()), len(np.unique(element[mos])) if mos.any() else 0
        # Side by side at the same nodes, the same in every value: these need no refinement.
        beside = len({(e[0], e[2], tuple(e[1])) for e, m in zip(elements, mos) if m})
        print(f"{path.split('/')[-1]:34} {n:8} {len(np.unique(colour)):8} {len(elements):9} {len(np.unique(element)):8} {t:11} {c:8} {t / c if c else 1:7.2f} {t - beside:7} {rounds:6} {seconds:6.2f}", flush=True)

if __name__ == "__main__": main()
