#!/usr/bin/env python3
"""A functional PTX interpreter (IEEE doubles, one thread at a time) for this lane's kernels.
It gives, without a GPU: (1) executed-instruction counts per element by class, (2) global bytes
loaded and stored per element by buffer, (3) an in-order dependency schedule in cycles using
published Volta latencies, (4) bit-exact reference outputs (oracle_*.npz) for the gpu lane,
(5) a three-ceiling roofline per card. The PTX file is read as data. Run: python3 -I ptx_interp.py"""
import re, struct, sys, json, math, collections, time
import numpy as np
H = "/home/claude/work/r4/hardware2"
M64 = (1 << 64) - 1; M32 = (1 << 32) - 1
def f2b(x): return struct.unpack('<Q', struct.pack('<d', x))[0]
def b2f(b): return struct.unpack('<d', struct.pack('<Q', b & M64))[0]
def sgn(x, bits):
    x &= (1 << bits) - 1
    return x - (1 << bits) if x >> (bits - 1) else x

# class: (latency in cycles, SASS instructions it lowers to, FP64-pipe instructions)
# latencies: Jia et al. (Volta): dependent issue 4 cycles single / integer, 8 double, 28 L1 load (as quoted by r3);
# div/sqrt/rcp: 8/8/5 dependent FP64 steps plus a seed (argued from the ptxas lowering measured in sass_static.py)
CLS = {'f_add': (8, 1, 1), 'f_sub': (8, 1, 1), 'f_mul': (8, 1, 1), 'f_fma': (8, 1, 1), 'f_div': (72, 22, 8), 'f_sqrt': (72, 26, 8),
       'f_rcp': (48, 17, 5), 'f_min': (12, 8, 1), 'f_absneg': (4, 1, 0), 'f_setp': (8, 1, 1), 'f_cvt': (8, 1, 1), 'f_selp': (4, 1, 0),
       'i': (4, 1, 0), 'i_div': (40, 25, 0), 'mov': (0, 0.5, 0), 'setp': (4, 1, 0), 'selp': (4, 1, 0), 'cvt': (4, 0.5, 0),
       'ld_param': (4, 0.5, 0), 'ld': (28, 1, 0), 'st': (4, 1, 0), 'bra': (4, 1, 0), 'ret': (0, 1, 0)}

def classify(op):
    p = op.split('.'); b = p[0]; ty = p[-1]
    if b in ('bra',): return 'bra'
    if b == 'ret': return 'ret'
    if b == 'mov': return 'mov'
    if b == 'ld': return 'ld_param' if 'param' in p else 'ld'
    if b == 'st': return 'st'
    if b == 'cvt': return 'f_cvt' if ('f64' in p or 'f32' in p) else 'cvt'
    if b == 'setp': return 'f_setp' if ty == 'f64' else 'setp'
    if b == 'selp': return 'f_selp' if ty == 'f64' else 'selp'
    if ty == 'f64':
        return {'add': 'f_add', 'sub': 'f_sub', 'mul': 'f_mul', 'fma': 'f_fma', 'div': 'f_div', 'sqrt': 'f_sqrt', 'rcp': 'f_rcp',
                'min': 'f_min', 'max': 'f_min', 'abs': 'f_absneg', 'neg': 'f_absneg'}[b]
    if b in ('div', 'rem'): return 'i_div'
    return 'i'

def parse(path):
    txt = open(path).read()
    globs = {}
    for m in re.finditer(r'^\.(?:global|const)\s+.*?\.b8\s+([\w$]+)\[(\d+)\]\s*=\s*\{([^}]*)\};', txt, flags=re.M):
        globs[m.group(1)] = bytearray(int(x) for x in m.group(3).split(','))
    ents = {}
    for m in re.finditer(r'^\.visible \.entry ([\w$]+)\(\n(.*?)\n\)\n\{\n(.*?)\n\}', txt, flags=re.M | re.S):
        name = m.group(1); params = re.findall(r'([\w$]+_param_\d+)', m.group(2))
        ins = []; labels = {}
        for ln in m.group(3).split('\n'):
            s = ln.strip()
            if not s or s.startswith('//'): continue
            if s.endswith(':'): labels[s[:-1]] = len(ins); continue
            if s.startswith('.'): continue
            s = s.rstrip(';'); pred = None
            mm = re.match(r'@(!?)(%\w+)\s+(.*)', s)
            if mm: pred = (mm.group(2), mm.group(1) == '!'); s = mm.group(3)
            sp = s.split(None, 1); op = sp[0]
            args = [a.strip() for a in sp[1].split(',')] if len(sp) > 1 else []
            if op.startswith('mov') and len(sp) > 1 and '{' in sp[1]:      # vector unpack / pack of 32-bit halves
                mu = re.match(r'\{\s*([^,}]+)\s*,\s*([^,}]+)\s*\}\s*,\s*(\S+)', sp[1]); mp_ = re.match(r'(\S+)\s*,\s*\{\s*([^,}]+)\s*,\s*([^,}]+)\s*\}', sp[1])
                args = ['{', mu.group(1), mu.group(2), mu.group(3)] if mu else ['}', mp_.group(1), mp_.group(2), mp_.group(3)]
            ins.append((op, args, pred, classify(op)))
        ents[name] = dict(ins=ins, labels=labels, params=params)
    return globs, ents

class Machine:
    def __init__(s, globs):
        s.bufs = []; s.names = []; s.sym = {}
        for k, v in globs.items(): s.sym[k] = s.add(k, v)
    def add(s, name, data):
        s.bufs.append(data); s.names.append(name); return len(s.bufs) << 32
    def run(s, ent, tid, block, pv, stats, traffic):
        ins = ent['ins']; labels = ent['labels']; R = {}
        special = {'%tid.x': tid % block, '%ctaid.x': tid // block, '%ntid.x': block}
        ready = {}; t = 0; sumlat = 0; n = 0; pc = 0
        def val(a):
            c = a[0]
            if c == '%':
                return special[a] if a in special else R.get(a, 0)
            if a[:2] == '0d' or a[:2] == '0f': return int(a[2:], 16)
            if c.isdigit() or c == '-': return int(a, 0)
            return s.sym[a]
        def wm(d, v):
            if d[1] == 'p': return 1 if v else 0
            if d[1] == 'r' and d[2] != 'd': return v & M32
            return v & M64
        def addr(a):
            a = a[1:-1]
            if '+' in a:
                b, o = a.split('+', 1); return (val(b) + int(o)) & M64, b
            return val(a), a
        while True:
            op, args, pred, cl = ins[pc]; pc += 1; n += 1
            lat = CLS[cl][0]; stats[cl] += 1; sumlat += lat
            srcs = []; dst = None
            if pred is not None:
                assert cl == 'bra'
                p = R.get(pred[0], 0); take = (not p) if pred[1] else bool(p)
                srcs = [pred[0]]
                if take: pc = labels[args[0]]
            elif cl == 'bra': pc = labels[args[0]]
            elif cl == 'ret':
                break
            else:
                P = op.split('.'); b = P[0]; ty = P[-1]
                if cl == 'mov' and args[0] == '{':
                    v_ = val(args[3]); srcs = [args[3]]
                    if args[1] != '_': R[args[1]] = v_ & M32; dst = args[1]
                    if args[2] != '_': R[args[2]] = (v_ >> 32) & M32; dst = args[2]
                elif cl == 'mov' and args[0] == '}':
                    dst = args[1]; R[dst] = (val(args[2]) & M32) | ((val(args[3]) & M32) << 32); srcs = args[2:4]
                elif cl == 'mov':
                    dst = args[0]; R[dst] = wm(dst, val(args[1])); srcs = [args[1]]
                elif cl == 'ld_param':
                    dst = args[0]; R[dst] = wm(dst, pv[args[1][1:-1]])
                elif cl == 'ld':
                    dst = args[0]; a, breg = addr(args[1]); size = 4 if ty[1:] == '32' else 8
                    k = (a >> 32) - 1; off = a & M32
                    R[dst] = int.from_bytes(s.bufs[k][off:off + size], 'little'); traffic[('ld', s.names[k])] += size; srcs = [breg]
                elif cl == 'st':
                    a, breg = addr(args[0]); size = 4 if ty[1:] == '32' else 8
                    k = (a >> 32) - 1; off = a & M32
                    s.bufs[k][off:off + size] = (val(args[1]) & ((1 << (8 * size)) - 1)).to_bytes(size, 'little')
                    traffic[('st', s.names[k])] += size; srcs = [breg, args[1]]
                elif cl in ('setp', 'f_setp'):
                    dst = args[0]; cmp_ = P[1]; x = val(args[1]); y = val(args[2]); srcs = args[1:3]
                    if ty == 'f64':
                        x = b2f(x); y = b2f(y); un = (x != x) or (y != y)
                        base = cmp_[:2]
                        r0 = {'eq': x == y, 'ne': x != y, 'lt': x < y, 'le': x <= y, 'gt': x > y, 'ge': x >= y}[base]
                        r = (un or r0) if cmp_.endswith('u') and len(cmp_) == 3 else (False if un else r0)
                    else:
                        bits = 32 if ty[1:] == '32' else 64
                        if ty[0] == 's': x = sgn(x, bits); y = sgn(y, bits)
                        else: x &= (1 << bits) - 1; y &= (1 << bits) - 1
                        r = {'eq': x == y, 'ne': x != y, 'lt': x < y, 'le': x <= y, 'gt': x > y, 'ge': x >= y,
                             'lo': x < y, 'ls': x <= y, 'hi': x > y, 'hs': x >= y}[cmp_]
                    R[dst] = 1 if r else 0
                elif cl in ('selp', 'f_selp'):
                    dst = args[0]; R[dst] = wm(dst, val(args[1]) if R.get(args[3], 0) else val(args[2])); srcs = args[1:4]
                elif cl in ('cvt', 'f_cvt'):
                    dst = args[0]; x = val(args[1]); srcs = [args[1]]; dty = P[-2]; sty = P[-1]
                    if dty == 'f64':
                        bits = 32 if sty[1:] == '32' else 64
                        R[dst] = f2b(float(sgn(x, bits) if sty[0] == 's' else x & ((1 << bits) - 1)))
                    elif sty == 'f64':
                        xf = b2f(x); rm = P[1]
                        iv = {'rzi': math.trunc, 'rni': round, 'rmi': math.floor, 'rpi': math.ceil}[rm](xf)
                        R[dst] = wm(dst, iv)
                    else:
                        sb = 32 if sty[1:] == '32' else 64
                        R[dst] = wm(dst, sgn(x, sb) if sty[0] == 's' else x & ((1 << sb) - 1))
                elif cl[0] == 'f':
                    dst = args[0]; srcs = args[1:]; x = b2f(val(args[1]))
                    if b in ('add', 'sub', 'mul', 'div', 'min', 'max'):
                        y = b2f(val(args[2]))
                        if b == 'add': r = x + y
                        elif b == 'sub': r = x - y
                        elif b == 'mul': r = x * y
                        elif b == 'div':
                            try: r = x / y
                            except ZeroDivisionError: r = float('nan') if (x == 0 or x != x) else math.copysign(float('inf'), x) * math.copysign(1.0, y)
                        elif b == 'min': r = y if x != x else (x if y != y else min(x, y))
                        else: r = y if x != x else (x if y != y else max(x, y))
                    elif b == 'fma': r = x * b2f(val(args[2])) + b2f(val(args[3]))   # not used by this PTX
                    elif b == 'sqrt': r = math.sqrt(x) if x >= 0 else float('nan')
                    elif b == 'rcp': r = 1.0 / x if x != 0 else math.copysign(float('inf'), x)
                    elif b == 'abs': r = abs(x)
                    elif b == 'neg': r = -x
                    else: raise NotImplementedError(op)
                    R[dst] = f2b(r)
                else:   # integer
                    dst = args[0]; srcs = args[1:]; bits = 32 if ty[1:] == '32' else 64; x = val(args[1])
                    y = val(args[2]) if len(args) > 2 else 0
                    if b == 'add': r = x + y
                    elif b == 'sub': r = x - y
                    elif b == 'mul':
                        if 'wide' in P: r = (sgn(x, 32) * sgn(y, 32)) if ty[0] == 's' else ((x & M32) * (y & M32))
                        else: r = x * y
                    elif b in ('div', 'rem'):
                        xx = sgn(x, bits) if ty[0] == 's' else x & ((1 << bits) - 1); yy = sgn(y, bits) if ty[0] == 's' else y & ((1 << bits) - 1)
                        q = int(xx / yy) if ty[0] == 's' else xx // yy
                        r = q if b == 'div' else xx - q * yy
                    elif b == 'shl': r = x << y
                    elif b == 'shr': r = (sgn(x, bits) >> y) if ty[0] == 's' else ((x & ((1 << bits) - 1)) >> y)
                    elif b == 'and': r = x & y
                    elif b == 'or': r = x | y
                    elif b == 'xor': r = x ^ y
                    elif b == 'not': r = (0 if x else 1) if ty == 'pred' else ~x
                    elif b == 'neg': r = -x
                    elif b == 'min': r = min(sgn(x, bits), sgn(y, bits)) if ty[0] == 's' else min(x, y)
                    elif b == 'max': r = max(sgn(x, bits), sgn(y, bits)) if ty[0] == 's' else max(x, y)
                    else: raise NotImplementedError(op)
                    R[dst] = wm(dst, r)
            # in-order issue: one instruction per cycle, waits for its operands
            ti = t + 1
            for a in srcs:
                if a and a[0] == '%':
                    ra = ready.get(a, 0)
                    if ra > ti: ti = ra
            t = ti
            if dst is not None: ready[dst] = t + lat
        end = max([t] + list(ready.values()))
        return n, end, sumlat

def measure(M, ent, nthreads, block, pv, threads=None):
    stats = collections.Counter(); traffic = collections.Counter(); N = 0; cyc = 0; sl = 0
    ids = range(nthreads) if threads is None else threads
    for tid in ids:
        n, end, sumlat = M.run(ent, tid, block, pv, stats, traffic); N += n; cyc += end; sl += sumlat
    k = len(ids)
    sass = sum(CLS[c][1] * v for c, v in stats.items()) / k
    fp = sum(CLS[c][2] * v for c, v in stats.items()) / k
    return dict(threads=k, ptx_dyn=N / k, sass_dyn_raw=sass, fp64_dyn=fp, chain_cycles=cyc / k, sumlat=sl / k,
                classes={c: v / k for c, v in sorted(stats.items())},
                traffic={f"{a}:{b}": v / k for (a, b), v in sorted(traffic.items())})

def static_expanded(ent):
    return sum(CLS[c][1] for (_, _, _, c) in ent['ins'])

def buf(M, name, arr):
    ba = bytearray(np.ascontiguousarray(arr).tobytes()); return M.add(name, ba), ba

if __name__ == "__main__":
    t00 = time.time()
    globs, ents = parse(H + "/spike2_kernels_sm89.ptx")
    sass_static = json.load(open(H + "/sass_counts_spike2.json"))["sm_80"]
    rng = np.random.default_rng(7); out = {}
    def kappa(name): return sass_static[name]['sass'] / static_expanded(ents[name])
    # ---- raw_diode ---------------------------------------------------------
    n = 1024; M = Machine(globs)
    v = rng.random(n) * 1.8; isat = np.full(n, 1e-14); vt, gmin, vcrit = 0.025852, 1e-12, 0.8
    pv_, _ = buf(M, 'v', v); pi_, _ = buf(M, 'is', isat); po_, bo = buf(M, 'out', np.zeros(n))
    P = 'raw_diode_param_'
    r = measure(M, ents['raw_diode'], n, 256, {P+'0': pv_, P+'1': pi_, P+'2': po_, P+'3': n, P+'4': f2b(vt), P+'5': f2b(gmin), P+'6': f2b(vcrit)})
    got = np.frombuffer(bytes(bo), dtype=np.float64); ref = isat * (np.exp(np.minimum(v, vcrit) / vt) - 1.0) + gmin * v
    r['check'] = dict(max_rel_vs_numpy=float(np.max(np.abs(got - ref) / np.abs(ref))), bit_equal_fraction=float(np.mean(got == ref)))
    np.savez(H + "/oracle_raw_diode.npz", v=v, is_=isat, vt=vt, gmin=gmin, vcrit=vcrit, out=got); out['raw_diode'] = r
    # ---- raw_mos -----------------------------------------------------------
    n = 1024; M = Machine(globs)
    cols = [rng.random(n) * 1.8, rng.random(n) * 1.8, rng.random(n) * 0.2, np.zeros(n), 1e-6 + rng.random(n) * 1e-5, np.full(n, 1e-7), 0.4 + rng.random(n) * 0.1, np.full(n, 2e-4)]
    pv = {}; P = 'raw_mos_param_'; obufs = []
    for c in range(8): pv[P + str(c)], _ = buf(M, f'in{c}', cols[c])
    for c in range(12):
        a, ba = buf(M, f'out{c}', np.zeros(n)); pv[P + str(8 + c)] = a; obufs.append(ba)
    mvt, mn, lam, cox = 0.025852, 1.3, 0.05, 8e-3
    pv[P+'20'] = n; pv[P+'21'] = f2b(mvt); pv[P+'22'] = f2b(mn); pv[P+'23'] = f2b(lam); pv[P+'24'] = f2b(cox)
    r = measure(M, ents['raw_mos'], n, 256, pv)
    outs = [np.frombuffer(bytes(b), dtype=np.float64) for b in obufs]
    vd, vg, vs, vb, w, l, vth0, kp = cols; nvt2 = 2.0 * mn * mvt; vgs = vg - vs; vds = vd - vs; vbs = vb - vs
    ex = np.exp((vgs - (vth0 - 0.1 * vbs)) / nvt2); vov = nvt2 * np.log1p(ex); rr = vds / vov; s_ = np.sqrt(1 + rr * rr); vde = vds / s_
    idr = kp * w / l * ((vov - 0.5 * vde) * vde) * (1 + lam * vds)
    r['check'] = dict(id_max_rel_vs_numpy=float(np.max(np.abs(outs[0] - idr) / np.abs(idr))), all_finite=bool(all(np.all(np.isfinite(o)) for o in outs)))
    np.savez(H + "/oracle_raw_mos.npz", **{f'in{c}': cols[c] for c in range(8)}, **{f'out{c}': outs[c] for c in range(12)}, vt=mvt, n=mn, lam=lam, cox=cox); out['raw_mos'] = r
    # ---- raw_assemble ------------------------------------------------------
    M = Machine(globs); slots = 512; cnt = rng.integers(1, 9, slots); ptr = np.zeros(slots + 1, np.uint32); ptr[1:] = np.cumsum(cnt)
    nsrc = 4096; srcv = rng.standard_normal(nsrc); idx = rng.integers(0, nsrc, int(ptr[-1])).astype(np.uint32)
    a0, bv = buf(M, 'vals', np.zeros(slots)); a1, _ = buf(M, 'src', srcv); a2, _ = buf(M, 'ptr', ptr); a3, _ = buf(M, 'idx', idx)
    P = 'raw_assemble_param_'
    r = measure(M, ents['raw_assemble'], slots, 256, {P+'0': a0, P+'1': a1, P+'2': a2, P+'3': a3, P+'4': slots})
    got = np.frombuffer(bytes(bv), dtype=np.float64); ref = np.zeros(slots)
    for i in range(slots):
        s_ = 0.0
        for q in range(ptr[i], ptr[i + 1]): s_ += srcv[idx[q]]
        ref[i] = s_
    r['check'] = dict(bit_equal=bool(np.array_equal(got, ref)), mean_contrib=float(cnt.mean())); out['raw_assemble'] = r
    # ---- raw_sptrsv_level (two row lengths) and _mrhs ----------------------
    def sptrsv(rowlen, nl, rows_n=128):
        M = Machine(globs); nx = 4096; name = 'raw_sptrsv_level' + ('_mrhs' if nl else '')
        L = max(nl, 1)
        x = rng.standard_normal(nx * L); b = rng.standard_normal(nx * L); rows = rng.permutation(np.arange(2048, 4096))[:rows_n].astype(np.uint32)
        lptr = (np.arange(nx + 1) * rowlen).astype(np.uint32); lcol = rng.integers(0, 2048, nx * rowlen).astype(np.uint32)
        lval = rng.standard_normal(nx * rowlen) * 1e-2; dinv = 1.0 + rng.random(nx)
        ax, bx = buf(M, 'x', x); ab, _ = buf(M, 'b', b); al, _ = buf(M, 'lval', lval); ac, _ = buf(M, 'lcol', lcol); ap, _ = buf(M, 'lptr', lptr); ar, _ = buf(M, 'rows', rows); ad, _ = buf(M, 'dinv', dinv)
        P = name + '_param_'; ln = rows_n * L
        pv = {P+'0': ax, P+'1': ab, P+'2': al, P+'3': ac, P+'4': ap, P+'5': ar, P+'6': ad, P+'7': ln}
        if nl: pv[P+'8'] = nl
        r = measure(M, ents[name], ln, 256, pv)
        got = np.frombuffer(bytes(bx), dtype=np.float64); ref = x.copy()
        for t in range(ln):
            lane = t % L; rw = int(rows[t // L]); s_ = b[rw * L + lane]
            for q in range(lptr[rw], lptr[rw + 1]): s_ = s_ - lval[q] * x[int(lcol[q]) * L + lane]
            ref[rw * L + lane] = s_ * dinv[rw]
        r['check'] = dict(bit_equal=bool(np.array_equal(got, ref)))
        if rowlen == 16 and not nl:
            np.savez(H + "/oracle_raw_sptrsv_level.npz", x_in=x, b=b, lval=lval, lcol=lcol, lptr=lptr, rows=rows, dinv=dinv, x_out=got)
        return r
    out['raw_sptrsv_level_r16'] = sptrsv(16, 0); out['raw_sptrsv_level_r64'] = sptrsv(64, 0)
    out['raw_sptrsv_level_mrhs_r16_nl8'] = sptrsv(16, 8, 32); out['raw_sptrsv_level_mrhs_r64_nl8'] = sptrsv(64, 8, 32)
    # ---- raw_refactor_pairs ------------------------------------------------
    M = Machine(globs); nl = 8; npair = 128; nv = 4096
    vv = 1.0 + rng.random(nv * nl); dstp = rng.permutation(np.arange(0, 2048))[:npair].astype(np.uint32)
    srcp = rng.integers(2048, 4096, npair).astype(np.uint32); mulp = rng.integers(2048, 4096, npair).astype(np.uint32)
    av, bvv = buf(M, 'v', vv); a1, _ = buf(M, 'dst', dstp); a2, _ = buf(M, 'src', srcp); a3, _ = buf(M, 'mul', mulp)
    P = 'raw_refactor_pairs_param_'
    r = measure(M, ents['raw_refactor_pairs'], npair * nl, 256, {P+'0': av, P+'1': a1, P+'2': a2, P+'3': a3, P+'4': npair * nl, P+'5': nl})
    got = np.frombuffer(bytes(bvv), dtype=np.float64); ref = vv.copy()
    for p in range(npair):
        for ln_ in range(nl):
            d = int(dstp[p]) * nl + ln_; ref[d] = vv[d] - vv[int(mulp[p]) * nl + ln_] * vv[int(srcp[p]) * nl + ln_]
    r['check'] = dict(bit_equal=bool(np.array_equal(got, ref)))
    np.savez(H + "/oracle_raw_refactor_pairs.npz", v_in=vv, dst=dstp, src=srcp, mul=mulp, nl=nl, v_out=got); out['raw_refactor_pairs_nl8'] = r

    for k_, r in out.items():
        base = k_.split('_r16')[0].split('_r64')[0].split('_nl8')[0]
        r['kappa'] = kappa(base); r['sass_dyn_scaled'] = r['sass_dyn_raw'] * r['kappa']; r['sass_static_sm80'] = sass_static[base]['sass']
    json.dump(out, open(H + "/ptx_dynamic.json", "w"), indent=1)
    print(f"{'kernel':34s} {'PTXdyn':>7s} {'SASSdyn':>8s} {'x kappa':>8s} {'static':>6s} {'FP64':>6s} {'ldB':>6s} {'stB':>5s} {'chain':>6s} {'sumlat':>6s}  check")
    for k_, r in out.items():
        ldb = sum(v for a, v in r['traffic'].items() if a.startswith('ld:') and 'exp_tab' not in a); stb = sum(v for a, v in r['traffic'].items() if a.startswith('st:'))
        r['ld_bytes'] = ldb; r['st_bytes'] = stb
        print(f"{k_:34s} {r['ptx_dyn']:7.1f} {r['sass_dyn_raw']:8.1f} {r['sass_dyn_scaled']:8.1f} {r['sass_static_sm80']:6d} {r['fp64_dyn']:6.1f} {ldb:6.1f} {stb:5.1f} {r['chain_cycles']:6.0f} {r['sumlat']:6.0f}  {r['check']}")
    print("\nper-class executed counts (raw_diode, raw_mos):")
    for k_ in ('raw_diode', 'raw_mos'): print(' ', k_, {c: round(v, 2) for c, v in out[k_]['classes'].items()})
    print("traffic per element:"); 
    for k_, r in out.items(): print(' ', k_, {a: round(v, 1) for a, v in r['traffic'].items()})
    # per inner pair of the triangular solve, by differencing row lengths 64 and 16
    for a, b_ in (('raw_sptrsv_level_r16', 'raw_sptrsv_level_r64'), ('raw_sptrsv_level_mrhs_r16_nl8', 'raw_sptrsv_level_mrhs_r64_nl8')):
        d = {q: (out[b_][q] - out[a][q]) / 48 for q in ('ptx_dyn', 'sass_dyn_raw', 'fp64_dyn', 'ld_bytes', 'chain_cycles', 'sumlat')}
        out[a + '_per_pair'] = d; print("per factor entry,", a, {q: round(v, 2) for q, v in d.items()})

    # ---- roofline ------------------------------------------------------------
    # fp64 = FP64 instructions/s (datasheet TFLOPS / 2; 4060: ESpice-measured DFMA 207 GFLOP/s); mem in B/s nominal
    cards = {'RTX 4060 laptop (H1)': dict(fp64=207e9 / 2, sms=24, f=2.04e9, mem=272e9, warps=48),
             'A100 80GB PCIe (H2)': dict(fp64=9.7e12 / 2, sms=108, f=1.41e9, mem=1935e9, warps=64),
             'H100 SXM (H2)': dict(fp64=34e12 / 2, sms=132, f=1.98e9, mem=3350e9, warps=64)}
    print("\nroofline, ns per element (pipe | issue | memory at 83% of nominal | chain with all warps resident) -> bound; one-thread latency")
    roof = {}
    for k_ in ('raw_diode', 'raw_mos', 'raw_assemble', 'raw_refactor_pairs_nl8'):
        r = out[k_]; roof[k_] = {}
        for cn, c in cards.items():
            sass = 0.5 * (r['sass_dyn_raw'] + r['sass_dyn_scaled'])
            tp = r['fp64_dyn'] / c['fp64'] * 1e9; ti = sass / (c['sms'] * 4 * 32 * c['f']) * 1e9
            tm = (r['ld_bytes'] + r['st_bytes']) / (0.83 * c['mem']) * 1e9
            tc = r['chain_cycles'] / c['f'] / (c['sms'] * c['warps'] * 32) * 1e9
            terms = dict(pipe=tp, issue=ti, memory=tm, chain=tc); bnd = max(terms, key=terms.get)
            lat1 = r['chain_cycles'] / c['f'] * 1e9; lat1b = 4 * sass / c['f'] * 1e9; lat1c = r['sumlat'] / c['f'] * 1e9
            roof[k_][cn] = dict(terms=terms, bound=bnd, ns=terms[bnd], thread_ns_schedule=lat1, thread_ns_4cyc=lat1b, thread_ns_alldep=lat1c)
            print(f"  {k_:24s} {cn:22s} {tp:8.4f} {ti:8.4f} {tm:8.4f} {tc:8.4f} -> {bnd:6s} {terms[bnd]:8.4f} ns | one thread: {lat1:7.0f} ns (schedule), {lat1b:7.0f} (4 cyc/instr), {lat1c:7.0f} (all dependent)")
    json.dump(dict(dynamic=out, roofline=roof), open(H + "/ptx_dynamic.json", "w"), indent=1)
    print(f"\nrun time {time.time() - t00:.1f} s")
