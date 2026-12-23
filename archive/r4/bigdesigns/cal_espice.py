"""Calibration against ESpice's recorded fill counts (docs/perf_research/02-baseline.md, dev/research/per-step-speed.md).
The four deck families of external/spice-bench/postlayout/gen.py (VAMS-Conformance-Suite) are RE-IMPLEMENTED here as element
lists (gen.py itself is not executed); transistors are 4-terminal linearised stamps (BSIM4 has no internal nodes in these decks:
ESpice's n is reproduced to within 1). Then: exact counts under AMD (ESpice orders with BTF + AMD) and METIS ND, round 2's
SuperLU/MMD counting method on the same matrix, and the full B1 suite on the 10k decks.
Run: python3 -I cal_espice.py counts        (all eight decks, counts only)
     python3 -I cal_espice.py suite logic   (B1 suite on <family>_10k)
"""
import sys, os, math, random, time, json
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *

STRAP = 16
ESPICE = {  # deck: (n, L+U, F, levels)   ESpice-measured
    'chain_1k': (4521, 54.6e3, 0.24e6, None), 'ring_1k': (4295, 59.3e3, 0.32e6, None), 'sram_1k': (1741, 45.0e3, 0.78e6, None),
    'logic_1k': (3967, 92.5e3, 1.77e6, None), 'chain_10k': (44925, 564e3, 2.87e6, 653), 'ring_10k': (44129, 624e3, 3.85e6, None),
    'sram_10k': (17053, 826e3, 40.1e6, 1034), 'logic_10k': (38619, 1675e3, 155.7e6, 910)}


class Deck:
    def __init__(self, seed=1):
        self.c = Ckt(); self.rng = random.Random(seed); self.names = {'0': GND, 'vdd': SUP}; self.nets = []; self.nt = 0; self.nvs = 1

    def N(self, name, t=T_WIRE):
        i = self.names.get(name)
        if i is None: i = self.names[name] = self.c.node(t)
        return i

    def source(self, name): self.names[name] = SIG; self.nvs += 1

    def net(self, name, nloads, seg):
        self.nets.append((name, nloads * seg)); return [f'{name}_{k * seg}' for k in range(nloads + 1)]

    def extract(self):
        c = self.c
        for i, (name, nseg) in enumerate(self.nets):
            cn = [0.0] * (nseg + 1)
            for k in range(nseg):
                um = self.rng.uniform(0.5, 4.0)
                c.res(self.N(f'{name}_{k}'), self.N(f'{name}_{k+1}'), um * 0.9 + (2.0 if k == 0 else 0.0))
                cn[k] += um * 0.06e-15; cn[k + 1] += um * 0.06e-15
            for k, v in enumerate(cn): c.cap(self.N(f'{name}_{k}'), GND, v)
            if i + 1 < len(self.nets):
                other, oseg = self.nets[i + 1]
                for k in range(0, min(nseg, oseg) + 1, 2):
                    c.cap(self.N(f'{name}_{k}'), self.N(f'{other}_{k}'), self.rng.uniform(0.5, 4.0) * 0.04e-15, cc=True)

    def rails(self, rows, cols):
        c = self.c
        for rail, pad in (('vd', 'vdd'), ('vs', '0')):
            for r in range(rows):
                for q in range(cols):
                    a = self.N(f'{rail}{r}_{q}', T_PDN); c.res(a, self.N(f'{rail}{r}_{q+1}', T_PDN), 0.3); c.cap(a, GND, 0.3e-15)
                for q in range(0, cols + 1, STRAP):
                    if r + 1 < rows: c.res(self.N(f'{rail}{r}_{q}', T_PDN), self.N(f'{rail}{r+1}_{q}', T_PDN), 0.2)
            for q in (0, cols): c.res(self.N(pad), self.N(f'{rail}0_{q}', T_PDN), 0.5)
        return lambda r, q: (f'vd{r}_{q}', f'vs{r}_{q}')

    def placement(self, ncells):
        cols = max(STRAP, int(math.sqrt(ncells * 4)) // STRAP * STRAP); rows = -(-ncells // cols)
        rail = self.rails(rows, cols); return lambda i: rail(i // cols, i % cols)

    def inst(self, name, cell, pins):
        c = self.c; N = self.N; p = [N(x) for x in pins]
        def M(d, g, s, b, w, isp): c.mos(d, g, s, b, w, isp); self.nt += 1
        if cell in ('inv', 'inv8'):
            a, y, vd, vs = p; k = 8 if cell == 'inv8' else 1
            M(y, a, vd, vd, 2 * k, True); M(y, a, vs, vs, k, False)
        elif cell == 'nand2':
            a, b, y, vd, vs = p; x = N(name + '.x', T_CELL)
            M(y, a, vd, vd, 2, True); M(y, b, vd, vd, 2, True); M(y, a, x, vs, 2, False); M(x, b, vs, vs, 2, False)
        elif cell == 'nor2':
            a, b, y, vd, vs = p; x = N(name + '.x', T_CELL)
            M(x, a, vd, vd, 4, True); M(y, b, x, vd, 4, True); M(y, a, vs, vs, 1, False); M(y, b, vs, vs, 1, False)
        elif cell == 'bit6t':
            bl, blb, wl, vd, vs = p; q = N(name + '.q', T_CELL); qb = N(name + '.qb', T_CELL)
            M(q, qb, vd, vd, 1, True); M(q, qb, vs, vs, 1.5, False); M(qb, q, vd, vd, 1, True); M(qb, q, vs, vs, 1.5, False)
            M(bl, wl, q, vs, 1, False); M(blb, wl, qb, vs, 1, False)
        elif cell == 'pre':
            bl, blb, pb, vd = p; M(bl, pb, vd, vd, 8, True); M(blb, pb, vd, vd, 8, True); M(bl, pb, blb, vd, 4, True)
        elif cell == 'wdrv':
            bl, we, vs = p; M(bl, we, vs, vs, 32, False)


def chain(d, size):
    stages = 50; n = max(1, size // (2 * stages)); place = d.placement(n * stages); clk = d.net('clk', n, 2); d.source('clk_0')
    for c in range(n):
        inp = clk[c + 1]
        for s in range(stages):
            pins = d.net(f'c{c}s{s}', 0 if s == stages - 1 else 1, 6)
            d.inst(f'c{c}s{s}', 'inv', [inp, pins[0], *place(c * stages + s)]); inp = pins[-1]

def ring(d, size):
    stages = 31; n = max(1, size // (2 * stages + 2)); place = d.placement(n * stages); en = d.net('en', n, 2); d.source('en_0')
    for g in range(n):
        pins = [d.net(f'r{g}s{s}', 1, 6) for s in range(stages)]
        d.inst(f'r{g}s0', 'nand2', [en[g + 1], pins[-1][1], pins[0][0], *place(g * stages)])
        for s in range(1, stages): d.inst(f'r{g}s{s}', 'inv', [pins[s - 1][1], pins[s][0], *place(g * stages + s)])

def logic(d, size):
    ngates = max(8, int(size / 3.3)); levels = min(12, max(2, ngates // 8)); width = -(-ngates // levels); rng = d.rng
    kinds = [[rng.choice(('inv', 'nand2', 'nand2', 'nor2')) for _ in range(width)] for _ in range(levels)]
    fanin = [[[(l - 1, min(width - 1, max(0, j + rng.randint(-3, 3))))]
              + ([(max(-1, l - rng.choice((1, 2))), min(width - 1, max(0, j + rng.randint(-3, 3))))] if kinds[l][j] != 'inv' else [])
              for j in range(width)] for l in range(levels)]
    loads = {}
    for l in range(levels):
        for j in range(width):
            for src in fanin[l][j]: loads.setdefault(src, []).append((l, j))
    pin = {}
    for j in range(width):
        pins = d.net(f'pi{j}', len(loads.get((-1, j), [])), 5); d.source(pins[0])
        for k, dst in enumerate(loads.get((-1, j), [])): pin[((-1, j), dst)] = pins[k + 1]
    place = d.placement(levels * width); outs = {}
    for l in range(levels):
        for j in range(width):
            pins = d.net(f'g{l}_{j}', len(loads.get((l, j), [])), 5); outs[(l, j)] = pins[0]
            for k, dst in enumerate(loads.get((l, j), [])): pin[((l, j), dst)] = pins[k + 1]
    for l in range(levels):
        for j in range(width):
            d.inst(f'g{l}_{j}', kinds[l][j], [*[pin[(src, (l, j))] for src in fanin[l][j]], outs[(l, j)], *place(l * width + j)])

def sram(d, size):
    rows = min(256, max(16, 2 ** round(math.log2(math.sqrt(size / 6) * 1.4)))); cols = max(2, size // (6 * rows))
    rail = d.rails(rows + 1, cols)
    for s in ('wb0', 'wb', 'we', 'pb'): d.source(s)
    wl = []
    for r in range(rows):
        pins = d.net(f'wl{r}', cols, 2); d.inst(f'wd{r}', 'inv8', ['wb0' if r == 0 else 'wb', pins[0], *rail(r, 0)]); wl.append(pins)
    for c in range(cols):
        bl = d.net(f'bl{c}', rows + 1, 2); blb = d.net(f'blb{c}', rows + 1, 2)
        for r in range(rows): d.inst(f'b{r}_{c}', 'bit6t', [bl[r + 1], blb[r + 1], wl[r][c + 1], *rail(r, c)])
        vd, vs = rail(rows, c)
        d.inst(f'p{c}', 'pre', [bl[0], blb[0], 'pb', vd]); d.inst(f'w{c}', 'wdrv', [(bl if c % 2 == 0 else blb)[-1], 'we', vs])

FAM = dict(chain=chain, ring=ring, logic=logic, sram=sram)

def build(fam, size):
    d = Deck(1); FAM[fam](d, size); d.extract()
    n_ideal = sum(1 for v in d.names.values() if v in (SUP, SIG))
    M = d.c.assemble(); M['n_equiv'] = M['counts']['n'] + n_ideal + d.nvs; M['nt'] = d.nt
    return M

if __name__ == '__main__':
    mode = sys.argv[1] if len(sys.argv) > 1 else 'counts'; t0 = time.time(); alpha = 1e12   # h = 2 ps, the decks' step cap
    if mode == 'counts':
        print('deck        | n_equiv (ESpice n) | nnz(A) | AMD exact: L+U (ESpice)  F (ESpice)  ratio F | depth (ESpice levels) widest | ND exact: F depth widest | round-2 method SuperLU/MMD: F  L+U')
        for size, tag in ((1000, '1k'), (10000, '10k')):
            for fam in ('chain', 'ring', 'sram', 'logic'):
                M = build(fam, size); A = A_of(M, alpha); e = ESPICE[f'{fam}_{tag}']
                a = exact_stats(A, 'AMD'); nd = exact_stats(A, 'ND'); s2 = slu_stats(A)
                print(f'{fam}_{tag:4s} T={M["nt"]:6d} | {M["n_equiv"]:6d} ({e[0]:6d}) | {A.nnz:7d} | {a["S"]:8d} ({e[1]:9.0f})  {a["F"]:.3e} ({e[2]:.3e})  {a["F"]/e[2]:5.2f} | '
                      f'{a["depth"]:5d} ({e[3]}) {a["wmax"]:4d} share>=64/256 {a["share"][64]:.2f}/{a["share"][256]:.2f} | {nd["F"]:.3e} {nd["depth"]:5d} {nd["wmax"]:4d} share>=256 {nd["share"][256]:.2f} | {s2["F"]:.3e} {s2["S"]:8d} depth {s2["depth"]}')
    else:
        fam = sys.argv[2]; size = int(sys.argv[3]) if len(sys.argv) > 3 else 10000
        M = build(fam, size); suite(f'ESpice replica {fam}_{size}', M, alpha=alpha, out=f'{os.path.dirname(os.path.abspath(__file__))}/out_replica_{fam}_{size}.json')
    print(f'[{time.time()-t0:.1f} s]')
