"""groups.py: which transistors of a deck are drawn alike, whatever they measure.

Wires contracted (`contract.py`), capacitors and every width, area and value left out, names blind; a transistor is its polarity, drain and source may change
places. `around(k)`: alike as far as k transistors away, any net; `cell`: the same place in the same group of transistors joined at their channels (a gate of a
standard cell, a bit of a memory with its access), whatever drives and loads it. A net a source holds is known by its waveform.
    groups.py <deck>...    how many groups each rule leaves, and the size of the group the median transistor is in"""
import sys, zlib
import numpy as np
from quotient import mix
from folded import flat
from contract import nets, number

U = np.uint64
def seed(text): return U(zlib.crc32(text.encode()) | zlib.adler32(text.encode()) << 32)

class Drawn:
    def __init__(self, elements, ohms=1000.0, cards=()):
        of = nets(elements, ohms); self.of = of
        self.ids = {n: i for i, n in enumerate(dict.fromkeys(["0"] + list(of.values())))}
        at = lambda n: self.ids[of.get(n, n)]
        self.which = [i for i, e in enumerate(elements) if e[0][0] == "m"]
        self.pins = np.array([[at(n) for n in elements[i][1]] for i in self.which], np.int64)          # d g s b
        self.nodes = [elements[i][1] for i in self.which]
        polar = {c.split()[1].lower(): c.split()[2].lower()[:4] for c in cards if c.lower().startswith(".model")}
        self.kind = np.array([seed(polar.get(elements[i][2].split()[0].lower(), elements[i][2].split()[0].lower())) for i in self.which])
        def value(text, key):
            word = next((w[len(key):] for w in text.lower().split() if w.startswith(key)), None)
            return 1.0 if word is None else number(word)
        self.w = np.array([value(elements[i][2], "w=") * value(elements[i][2], "m=") for i in self.which])
        self.l = np.array([value(elements[i][2], "l=") for i in self.which])
        n = len(self.ids)
        self.known = np.zeros(n, bool); self.known[0] = True
        self.first = np.full(n, U(7)); self.first[0] = U(1)
        for k, nodes, text in elements:
            if k[0] == "v" and "0" in nodes:
                node = at(nodes[0] if nodes[1] == "0" else nodes[1]); self.known[node] = True; self.first[node] = seed(" ".join(text.split()))
        self.first = mix(self.first)

    def hashes(self, colour, outside=None):
        """Each transistor's hash and what each of its nodes sees of it. `outside` nodes at the gate say nothing but that."""
        d, g, s, b = self.pins.T
        gate = colour[g] if outside is None else np.where(outside, U(99), colour[g])
        ends = mix(colour[d] + U(11)) + mix(colour[s] + U(11))
        own = mix(self.kind + ends); own = mix(own + gate * U(3)); own = mix(own + colour[b] * U(5))
        return own

    def spread(self, colour, own, outside=None):
        d, g, s, b = self.pins.T
        seen = np.zeros(len(colour), U)
        # At a channel's end what stands at the other counts.
        np.add.at(seen, d, mix(own + colour[s] + U(1))); np.add.at(seen, s, mix(own + colour[d] + U(1)))
        if outside is None: np.add.at(seen, g, mix(own + U(2)))
        else: np.add.at(seen, g[~outside], mix(own[~outside] + U(2)))
        new = mix(colour * U(3) + mix(seen))
        new[self.known] = colour[self.known]
        return new

    def around(self, k):
        colour = self.first.copy(); own = self.hashes(colour); count = 0
        for _ in range(k):
            colour = self.spread(colour, own); own = self.hashes(colour)
            now = len(np.unique(own))
            if now == count: break
            count = now
        return np.unique(own, return_inverse=True)[1]

    def cells(self):
        """(cell of each transistor, its place in the cell): the channel-connected groups."""
        up = np.arange(len(self.first))
        def root(n):
            while up[n] != n: up[n] = up[up[n]]; n = up[n]
            return n
        for d, _, s, _ in self.pins:
            if self.known[d] or self.known[s]: continue
            a, b = root(d), root(s)
            if a != b: up[b] = a
        home = np.array([root(s if self.known[d] else d) for d, _, s, _ in self.pins])
        gates = np.array([-1 if self.known[g] else root(g) for g in self.pins[:, 1]])
        return home, gates != home

    def cell(self):
        home, outside = self.cells(); outside &= ~self.known[self.pins[:, 1]]
        colour = self.first.copy(); count = 0
        # A known net is a supply or an input: an input at a gate is a wire like any other.
        gate_known = self.known[self.pins[:, 1]]
        out = outside | gate_known
        while True:
            own = self.hashes(colour, out); now = len(np.unique(own))
            if now == count: break
            count = now; colour = self.spread(colour, own, out)
        # The whole cell's shape besides the place in it.
        total = np.zeros(len(colour), U); np.add.at(total, home, mix(own + U(13)))
        return np.unique(mix(own + total[home]), return_inverse=True)[1]

def main():
    print(f"{'deck':26} {'nets':>7} {'mos':>7}   groups by: " + " ".join(f"{h:>15}" for h in ("cell", "around 1", "around 2", "around 3", "all around")) + "   (groups, group of the median transistor)")
    np.seterr(over="ignore")
    for path in sys.argv[1:]:
        elements, cards = flat(path); drawn = Drawn(elements, cards=cards); out = []
        for group in (drawn.cell(), drawn.around(1), drawn.around(2), drawn.around(3), drawn.around(10 ** 6)):
            size = np.bincount(group); out.append(f"{len(size):8} {int(np.median(size[group])):6}")
        print(f"{path.split('/')[-1][:-4]:26} {len(drawn.ids):7} {len(drawn.which):7}              " + " ".join(out), flush=True)

if __name__ == "__main__": main()
