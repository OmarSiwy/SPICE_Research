"""Real post-layout structure from public sign-off data (sky130, OpenLane/OpenRCX):
  REAL  : signal-net parasitics (R, ground C, coupling C) and instance/pin connectivity from the SPEF; transistor-level cell
          topology from the sky130_fd_sc_hd .spice subcircuits; cell placement, row rails (met1 FOLLOWPIN), vertical stripes
          (met4) and via-stack positions of both supply nets from the DEF.
  SYNTH : linearised transistor values (gm, gds, caps by a random gate level, lib.Ckt.assemble); sheet resistances (met1 0.125,
          met4 0.047, met5 0.029 ohm/sq nominal), 3 ohm per via stack, 0.5 ohm pads at both ends of every top-layer stripe,
          0.1 fF per rail node, 1.5 fF per decap site, 100 ohm external driver on every input port.
Run: python3 -I spef_build.py <name> <spef> <def> <cells_dir> [alpha] [flags: nokrylov nond]
The assembled pieces are cached as cache_<name>.pkl (written and read only by this script).
"""
import sys, os, re, time, pickle, glob
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lib import *
HERE = os.path.dirname(os.path.abspath(__file__))
LAST = None


def parse_spef(path):
    tok = {}; parent = []
    def nid(t):
        i = tok.get(t)
        if i is None: i = tok[t] = len(parent); parent.append(i)
        return i
    def find(i):
        while parent[i] != i: parent[i] = parent[parent[i]]; i = parent[i]
        return i
    names = {}; R = []; C = []; CC = {}; inst_pins = {}; inst_cell = {}; in_ports = []
    sec = 'hdr'; cunit = 1e-12; conn = []; res = []; nnets = 0
    with open(path) as f:
        for line in f:
            c0 = line[:1]
            if c0 == '*':
                if line.startswith('*D_NET'): sec = 'net'; conn = []; res = []; nnets += 1
                elif line.startswith('*CONN'): sec = 'conn'
                elif line.startswith('*CAP'): sec = 'cap'
                elif line.startswith('*RES'): sec = 'res'
                elif line.startswith('*END'):
                    touched = set()
                    for a, b, v in res: touched.add(a); touched.add(b); R.append((a, b, v))
                    if conn:
                        anchor = next((x for x in conn if x in touched), conn[0])
                        for x in conn:
                            if x not in touched and x != anchor:
                                ra, rb = find(x), find(anchor)
                                if ra != rb: parent[ra] = rb
                    sec = 'idle'
                elif sec == 'conn':
                    t = line.split()
                    if t[0] == '*I':
                        inst, pin = t[1].rsplit(':', 1); i = nid(t[1]); conn.append(i)
                        inst_pins.setdefault(inst, {})[pin] = i
                        if '*D' in t: inst_cell[inst] = t[t.index('*D') + 1]
                    elif t[0] == '*P':
                        i = nid(t[1]); conn.append(i)
                        if len(t) > 2 and t[2] == 'I': in_ports.append(i)
                elif line.startswith('*NAME_MAP'): sec = 'map'
                elif line.startswith('*PORTS'): sec = 'ports'
                elif line.startswith('*C_UNIT'):
                    t = line.split(); cunit = float(t[1]) * {'PF': 1e-12, 'FF': 1e-15}[t[2]]
                elif sec == 'map':
                    t = line.split()
                    if len(t) >= 2: names[t[0]] = t[1].replace('\\', '')
            elif sec == 'cap':
                t = line.split()
                if len(t) == 3: C.append((nid(t[1]), float(t[2]) * cunit))
                elif len(t) == 4:
                    a, b = nid(t[1]), nid(t[2]); k = (a, b) if a < b else (b, a); e = CC.get(k)
                    if e is None: CC[k] = [float(t[3]) * cunit, 1]
                    else: e[0] += float(t[3]) * cunit; e[1] += 1
            elif sec == 'res':
                t = line.split()
                if len(t) >= 4: res.append((nid(t[1]), nid(t[2]), float(t[3])))
    root = np.array([find(i) for i in range(len(parent))], np.int64)
    uniq, comp = np.unique(root, return_inverse=True)
    twice = sum(1 for e in CC.values() if e[1] >= 2)
    info = dict(nets=nnets, tokens=len(parent), nodes=len(uniq), R=len(R), C=len(C), CC=len(CC), CC_listed_twice=twice, insts=len(inst_pins))
    return dict(comp=comp, nn=len(uniq), R=R, C=C, CC=CC, inst_pins=inst_pins, inst_cell=inst_cell, names=names, in_ports=in_ports, info=info)


def load_cells(cdir):
    idx = {os.path.basename(p)[:-6]: p for p in glob.glob(f'{cdir}/cells/*/sky130_fd_sc_hd__*.spice')}
    cache = {}
    def get(cell):
        if cell in cache: return cache[cell]
        p = idx.get(cell); out = None
        if p:
            lines = []
            for ln in open(p):
                if ln.startswith('+') and lines: lines[-1] += ' ' + ln[1:].strip()
                else: lines.append(ln.strip())
            ports, mos, rs = [], [], []
            for ln in lines:
                t = ln.split()
                if not t: continue
                if t[0].lower() == '.subckt': ports = t[2:]
                elif t[0][0] in 'XxMm' and len(t) >= 6 and ('fet' in t[5]):
                    w = next((float(re.sub(r'[^0-9.e+\-]', '', q.split('=')[1])) for q in t if q.lower().startswith('w=')), 650000.0)
                    mos.append((t[1], t[2], t[3], t[4], 'pfet' in t[5], max(w / 650000.0, 0.2)))
                elif t[0][0] in 'RrXx' and len(t) >= 4 and 'res' in ln: rs.append((t[1], t[2]))
            out = (ports, mos, rs)
        cache[cell] = out; return out
    return get


def parse_def(path):
    comps = {}; wires = {}; vias = {}; sec = None; net = None; last = (0, 0)
    pat = re.compile(r'(?:ROUTED|NEW)\s+(\w+)\s+(\d+)\s+\+\s+SHAPE\s+(\w+)\s+\(\s*(\S+)\s+(\S+)\s*\)\s*(?:\(\s*(\S+)\s+(\S+)\s*\))?\s*(\w+)?')
    cpat = re.compile(r'^\s*-\s+(\S+)\s+(\S+).*?\+\s+(?:PLACED|FIXED)\s+\(\s*(-?\d+)\s+(-?\d+)\s*\)')
    with open(path) as f:
        for line in f:
            if line.startswith('COMPONENTS'): sec = 'c'; continue
            if line.startswith('SPECIALNETS'): sec = 's'; continue
            if line.startswith('END '): sec = None; continue
            if sec == 'c':
                m = cpat.match(line)
                if m: comps[m.group(1).replace('\\', '')] = (m.group(2), int(m.group(3)), int(m.group(4)))
            elif sec == 's':
                s = line.strip()
                if s.startswith('- '): net = s.split()[1]; wires[net] = []; vias[net] = set()
                m = pat.search(line)
                if m and net:
                    layer, width, shape, x1, y1, x2, y2, via = m.groups(); x1 = int(x1); y1 = int(y1)
                    if x2 is None:
                        if via: vias[net].add((x1, y1))
                        continue
                    x2 = x1 if x2 == '*' else int(x2); y2 = y1 if y2 == '*' else int(y2)
                    if abs(x2 - x1) + abs(y2 - y1) < 5000: continue
                    if y1 == y2: wires[net].append((layer, 'h', y1, min(x1, x2), max(x1, x2), int(width)))
                    elif x1 == x2: wires[net].append((layer, 'v', x1, min(y1, y2), max(y1, y2), int(width)))
    return comps, wires, vias


RSHEET = {'met1': 0.125, 'met2': 0.125, 'met3': 0.047, 'met4': 0.047, 'met5': 0.029}

def build(spef, deff, cdir):
    t0 = time.time(); S = parse_spef(spef); print('  SPEF (real):', S['info'], f'[{time.time()-t0:.1f} s]')
    comps, wires, vias = parse_def(deff); get = load_cells(cdir)
    c = Ckt(); comp = S['comp']
    for _ in range(S['nn']): c.node(T_WIRE)
    for a, b, v in S['R']:
        if comp[a] != comp[b]: c.res(int(comp[a]), int(comp[b]), v)
    for a, v in S['C']: c.cap(int(comp[a]), GND, v)
    for (a, b), (v, k) in S['CC'].items():
        if comp[a] != comp[b]: c.cap(int(comp[a]), int(comp[b]), v / k, cc=True)
    for a in S['in_ports']: c.res(int(comp[a]), SIG, 100.0)
    # ---- supply nets from the DEF
    pw = next((k for k in wires if k.upper() in ('VPWR', 'VCCD1', 'VDD', 'VCCD')), None); gn = next((k for k in wires if k.upper() in ('VGND', 'VSSD1', 'VSS', 'VSSD')), None)
    pdn = {}; onwire = {}; stat = {}
    def pnode(net, wi, pos):
        k = (net, wi, pos); i = pdn.get(k)
        if i is None: i = pdn[k] = c.node(T_PDN); onwire.setdefault((net, wi), []).append((pos, i))
        return i
    rails = {}
    for net, pad in ((pw, SUP), (gn, GND)):
        W = wires[net]; hs = [(i, w) for i, w in enumerate(W) if w[1] == 'h']; vs = [(i, w) for i, w in enumerate(W) if w[1] == 'v']
        rails[net] = {w[2]: (i, w) for i, w in hs if w[0] == 'met1'}
        nv = 0; miss = 0
        for i, h in hs:
            for j, v in vs:
                if h[0] != v[0] and h[3] <= v[2] <= h[4] and v[3] <= h[2] <= v[4]:
                    if vias[net] and (v[2], h[2]) not in vias[net]: miss += 1
                    c.res(pnode(net, i, v[2]), pnode(net, j, h[2]), 3.0); nv += 1
        top = max((w[0] for w in W), key=lambda L: int(L[3:]))
        stat[net] = dict(rails=len(rails[net]), wires_by_layer={L: sum(1 for w in W if w[0] == L) for L in sorted({w[0] for w in W})}, via_stacks=nv, crossings_without_listed_via=miss, top=top)
    def taps(x, y):
        out = []
        for net in (pw, gn):
            rr = rails[net]; cand = [yy for yy in (y, y + 2720) if yy in rr]
            yy = cand[0] if cand else min(rr, key=lambda q: abs(q - y)); i, w = rr[yy]
            out.append(pnode(net, i, min(max(x, w[3]), w[4])))
        return out
    # ---- cells
    nmos = 0; missing = {}; ndecap = 0; placed = 0; npriv = 0
    for name, (cell, x, y) in comps.items():
        if 'decap' in cell:
            vd, vs_ = taps(x, y); c.cap(vd, vs_, 1.5e-15 * int(cell.rsplit('_', 1)[1])); ndecap += 1
    for inst, pins in S['inst_pins'].items():
        cell = S['inst_cell'].get(inst); nm = S['names'].get(inst, inst); cd = get(cell) if cell else None
        if cd is None: missing[cell] = missing.get(cell, 0) + 1; continue
        pl = comps.get(nm)
        if pl is None: missing['<unplaced>'] = missing.get('<unplaced>', 0) + 1; continue
        placed += 1; vd, vs_ = taps(pl[1], pl[2]); ports, mos, rs = cd; loc = {}
        def N(p):
            if p in pins: return int(comp[pins[p]])
            if p in ('VPWR', 'VPB'): return vd
            if p in ('VGND', 'VNB'): return vs_
            i = loc.get(p)
            if i is None: i = loc[p] = c.node(T_CELL)
            return i
        for d, g, s, b, isp, w in mos: c.mos(N(d), N(g), N(s), N(b), w, isp); nmos += 1
        for a, b in rs: c.res(N(a), N(b), 500.0)
        npriv += len(loc)
    # ---- wire resistors along rails and stripes, rail capacitance, pads
    nseg = 0
    for (net, wi), lst in onwire.items():
        w = wires[net][wi]; lst.sort(); rs_ = RSHEET.get(w[0], 0.1)
        for (p0, a), (p1, b) in zip(lst[:-1], lst[1:]): c.res(a, b, rs_ * (p1 - p0) / w[5]); nseg += 1
        for _, a in lst: c.cap(a, GND, 0.1e-15)
        if w[0] == stat[net]['top']:
            pad = SUP if net == pw else GND; c.res(lst[0][1], pad, 0.5); c.res(lst[-1][1], pad, 0.5)
    print(f'  DEF (real geometry): components {len(comps)}, supply nets {pw}/{gn}: {stat}')
    print(f'  cells flattened {placed} -> {nmos} transistors, {npriv} cell-internal or unconnected-pin nodes; decap cells {ndecap}; PDN nodes {len(pdn)}, PDN segments {nseg}; skipped: {missing}')
    global LAST
    hist = {}
    for inst in S['inst_pins']:
        cl = S['inst_cell'].get(inst, '?'); hist[cl] = hist.get(cl, 0) + 1
    LAST = dict(ckt=c, cells=hist, spef=S['info'], stat=dict(placed=placed, nmos=nmos, npriv=npriv, ndecap=ndecap, pdn=len(pdn), missing=missing))
    return None


if __name__ == '__main__':
    name, spef, deff, cdir = sys.argv[1:5]; alpha = float(sys.argv[5]) if len(sys.argv) > 5 else 2e11; flags = sys.argv[6:]
    t0 = time.time(); pk = f'{HERE}/cache_{name}.pkl'
    if os.path.exists(pk): M = pickle.load(open(pk, 'rb'))
    else:
        M = build(spef, deff, cdir); pickle.dump(M, open(pk, 'wb'), protocol=4); print(f'  built in {time.time()-t0:.1f} s')
    if 'buildonly' not in flags:
        suite(f'{name} (real SPEF + DEF + sky130 cells), alpha={alpha:g}', M, alpha=alpha, do_nd='nond' not in flags, do_krylov='nokrylov' not in flags,
              out=f'{HERE}/out_{name}_{alpha:g}.json')
    print(f'[{time.time()-t0:.1f} s]')
