"""X2: narrow representations for DEVICE EVALUATION, on the shared example's residual rows and charge difference.
Compared against an 80-bit long-double reference:  f64 | plain f32 | pair-of-f32 ("double-single", FMA emulated exactly
through f64) | delta-f32 against an f64 anchor (round-1 A3).  Reports achieved bits and f32 operations per evaluation.
Run: python3 -I x2_precision_eval.py
"""
import numpy as np
f32, f64, LD = np.float32, np.float64, np.longdouble
OPS = [0]
def op(k=1): OPS[0] += k
# ---------- error-free transformations on float32 arrays ----------
def two_sum(a, b): op(6); s = a + b; bb = s - a; return s, (a - (s - bb)) + (b - bb)
def fast_two_sum(a, b): op(3); s = a + b; return s, b - (s - a)
def two_prod(a, b): op(2); p = a * b; return p, (a.astype(f64) * b.astype(f64) - p.astype(f64)).astype(f32)   # exact: 24+24 bits fit f64
def fma(a, b, c): op(1); return (a.astype(f64) * b.astype(f64) + c.astype(f64)).astype(f32)
class DS:
    __slots__ = ('h', 'l')
    def __init__(s, h, l): s.h, s.l = h, l
    @staticmethod
    def of(x): x = np.asarray(x, f64); h = x.astype(f32); return DS(h, (x - h.astype(f64)).astype(f32))
    def val(s): return s.h.astype(f64) + s.l.astype(f64)
    def __add__(x, y):                                   # accurate pair + pair (Joldes-Muller-Popescu Alg. 6), 20 ops
        if not isinstance(y, DS): y = DS.of(np.broadcast_to(f64(y), x.h.shape))
        sh, sl = two_sum(x.h, y.h); th, tl = two_sum(x.l, y.l); op(1); c = sl + th
        vh, vl = fast_two_sum(sh, c); op(1); w = tl + vl; return DS(*fast_two_sum(vh, w))
    def __neg__(x): return DS(-x.h, -x.l)
    def __sub__(x, y): return x + (-y if isinstance(y, DS) else -f64(y))
    def __mul__(x, y):                                   # pair x pair with FMA (Alg. 12), 9 ops
        if not isinstance(y, DS): y = DS.of(np.broadcast_to(f64(y), x.h.shape))
        ch, cl1 = two_prod(x.h, y.h); op(1); tl0 = x.l * y.l; tl1 = fma(x.h, y.l, tl0); cl2 = fma(x.l, y.h, tl1); op(1); cl3 = cl1 + cl2
        return DS(*fast_two_sum(ch, cl3))
    def __truediv__(x, y):                               # pair / pair (Alg. 17 shape)
        if not isinstance(y, DS): y = DS.of(np.broadcast_to(f64(y), x.h.shape))
        op(1); th = x.h / y.h; r = y * DS(th, np.zeros_like(th)); op(3); d = (x.h - r.h) + (x.l - r.l); op(1); tl = d / y.h
        return DS(*fast_two_sum(th, tl))
LN2 = DS.of(np.array(np.log(LD(2)), dtype=LD).astype(f64))   # two-word ln 2 from the long-double value
def ds_const(x_ld, shape): h = np.full(shape, f32(x_ld)); return DS(h, np.full(shape, f32(LD(x_ld) - LD(h[0])) if h.size else f32(0)))
def ds_exp(x):                                           # QD-style: reduce by ln2, scale by 2^-8, Taylor(8) of expm1, square back
    op(2); k = np.rint(x.h / f32(0.6931471805599453)).astype(f32)
    ln2 = ds_const(np.log(LD(2)), x.h.shape)
    r = x - ln2 * DS(k, np.zeros_like(k)); r = DS(r.h / f32(256), r.l / f32(256)); op(2)
    p = DS.of(np.full(x.h.shape, 1.0 / 40320)); 
    for c in (1.0 / 5040, 1.0 / 720, 1.0 / 120, 1.0 / 24, 1.0 / 6, 0.5, 1.0): p = p * r + DS.of(np.full(x.h.shape, c))
    p = p * r                                            # p = expm1(r) to ~r^9/9!
    for _ in range(8): p = DS(p.h * f32(2), p.l * f32(2)) + p * p; op(2)
    e = p + 1.0; s = np.ldexp(f32(1), k.astype(np.int32)); op(2); return DS(e.h * s, e.l * s)

VT, VDD = 25.852e-3, 5.0
P = dict(RD=4e3, RE=1e3, k=2e-3, vth=0.5, lam=0.05, IS=1e-14, bf=100.0, br=2.0, C0=100e-9, a=0.1)
xop = np.array([3.5981, 2.9042, 2.8754, 2.8754e-3]); u = 1.0      # near the shared example's operating point
rng = np.random.default_rng(0); N = 4000
mag = 10.0 ** rng.uniform(-9, -2, (N, 2)); d = mag * rng.choice([-1, 1], (N, 2))
vd, ve, iL = xop[0] + d[:, 0], xop[1] + d[:, 1], np.full(N, xop[3])

def rows(vd, ve, iL, T, exp):                            # generic over the number type
    vov = u - P['vth']; ID = (vd * P['lam'] + 1.0) * (0.5 * P['k'] * vov * vov)
    IF = (exp((vd - ve) / VT) - 1.0) * P['IS']; IR = (exp((vd - VDD) / VT) - 1.0) * P['IS']
    f0 = (vd - VDD) / P['RD'] + ID + IF / P['bf'] + IR / P['br']
    f1 = ve / P['RE'] - (IF * (1 + 1 / P['bf']) - IR) + iL
    return f0, f1
ref0, ref1 = rows(vd.astype(LD), ve.astype(LD), iL.astype(LD), LD, np.exp)
scale0 = np.abs((vd - VDD) / P['RD']) + 0.5 * P['k'] * (u - P['vth']) ** 2      # sum of |terms| of row 0 (A)
def bits(err, scale): e = np.max(np.abs(err.astype(LD)) / scale); return -np.log2(float(e)) if e > 0 else np.inf
a0, a1 = rows(vd, ve, iL, f64, np.exp)
b0, b1 = rows(vd.astype(f32), ve.astype(f32), iL.astype(f32), f32, np.exp)
OPS[0] = 0; c0, c1 = rows(DS.of(vd), DS.of(ve), DS.of(iL), DS, ds_exp); ops_ds = OPS[0]
# delta-f32 against an f64 anchor at xop (branch differences formed in f64, then cast)
va, vea = xop[0], xop[1]; A0, A1 = rows(np.array([va]), np.array([vea]), np.array([xop[3]]), f64, np.exp)
eF, eR = np.exp((va - vea) / VT), np.exp((va - VDD) / VT)
dvd = (vd - va).astype(f32); dvde = ((vd - va) - (ve - vea)).astype(f32); dve = (ve - vea).astype(f32)
dIF = f32(P['IS'] * eF) * np.expm1(dvde / f32(VT)); dIR = f32(P['IS'] * eR) * np.expm1(dvd / f32(VT))
dID = dvd * f32(P['lam'] * 0.5 * P['k'] * (u - P['vth']) ** 2)
df0 = dvd / f32(P['RD']) + dID + dIF / f32(P['bf']) + dIR / f32(P['br']); df1 = dve / f32(P['RE']) - (dIF * f32(1 + 1 / P['bf']) - dIR)
e0, e1 = A0[0] + df0.astype(f64), A1[0] + df1.astype(f64)
ops_f64 = 2 * 3 + 2 * 21 + 14                              # 2 exp (~21 flops each, ESpice's count), 2 divides by VT, ~20 other
ops_delta = 2 * 3 + 2 * 25 + 16                            # 2 expm1 (~25 f32 ops), rest; anchor f32 casts not counted
print('Row 0 (KCL at the drain/base node; terms ~0.35 mA) and row 1, 4,000 points within 1e-9..1e-2 V of the anchor')
print(f'{"arithmetic":34s} {"bits of sum|terms| (row0)":>26s} {"max |err| row0 (A)":>20s} {"max |err| row1 (A)":>20s} {"narrow ops/eval":>16s}')
for nm, r0, r1, ops in (('f64', a0, a1, f'{ops_f64} f64'), ('plain f32', b0, b1, f'{ops_f64} f32'),
                        ('pair of f32 (QD-style exp)', c0.val(), c1.val(), f'{ops_ds} f32'),
                        ('delta-f32 on f64 anchor', e0, e1, f'~{ops_delta} f32')):
    print(f'{nm:34s} {bits(r0 - ref0, scale0):26.1f} {float(np.max(np.abs(r0 - ref0))):20.2e} {float(np.max(np.abs(r1 - ref1))):20.2e} {ops:>16s}')
# delta error against distance from the anchor
print('\ndelta-f32: max |err| of row 0 by distance from the anchor (the error is u_f x |change|, not u_f x |value|)')
dist = np.maximum(np.abs(d[:, 0]), np.abs(d[:, 1]))
for lo, hi in ((1e-9, 1e-7), (1e-7, 1e-5), (1e-5, 1e-3), (1e-3, 1e-2)):
    m = (dist >= lo) & (dist < hi)
    print(f'   |dv| in [{lo:.0e},{hi:.0e}) V: delta {float(np.max(np.abs(e0 - ref0)[m])):.1e} A   pair {float(np.max(np.abs(c0.val() - ref0)[m])):.1e} A   f64 {float(np.max(np.abs(a0 - ref0)[m])):.1e} A   f32 {float(np.max(np.abs(b0 - ref0)[m])):.1e} A')
# ---------- charge difference q(v+dv) - q(v), q = C0 (v + a v^2 / 2) ----------
print('\nCharge difference dq = q(vo+dv)-q(vo), vo = 2.8754 V, C0 = 100 nF: relative error of dq; and error current at h = 1 ns')
vo = xop[2]
def q(v): return (v * v * (0.5 * P['a']) + v) * P['C0']
for dv in (1e-3, 1e-5, 1e-7, 1e-9):
    dvs = dv * (1 + rng.random(2000)); v1 = vo + dvs
    ref = (LD(P['C0']) * (v1.astype(LD) - LD(vo)) * (1 + LD(P['a']) * LD(vo) + LD(0.5 * P['a']) * (v1.astype(LD) - LD(vo))))
    r64 = q(v1) - q(vo); r32 = (q(v1.astype(f32)) - q(np.full(2000, vo, f32))).astype(f64)
    rds = (q(DS.of(v1)) - q(DS.of(np.full(2000, vo)))).val()
    dd = (v1 - vo).astype(f32); rdl = (f32(P['C0']) * (dd + f32(P['a'] * vo) * dd + f32(0.5 * P['a']) * dd * dd)).astype(f64)
    rel = lambda r: float(np.max(np.abs((r - ref) / ref)))
    print(f'   dv ~ {dv:.0e} V: f64 {rel(r64):.1e}   f32 {rel(r32):.1e}   pair-of-f32 {rel(rds):.1e}   delta-f32 {rel(rdl):.1e}   '
          f'| error current at 1 ns: f64 {rel(r64)*float(np.max(np.abs(ref)))/1e-9:.1e} A, pair {rel(rds)*float(np.max(np.abs(ref)))/1e-9:.1e} A, delta {rel(rdl)*float(np.max(np.abs(ref)))/1e-9:.1e} A')
print('\nBreak-even budgets (f32 operations affordable per f64 operation): H0 CPU = 2, H2 = 2 (A100: 19.5/9.7; H100: 67/34), H1 4060 = 27..60.6 (ESpice 14-precision.md).')
print(f'Measured here on the toy rows: pair-of-f32 costs {ops_ds / ops_f64:.1f} f32 ops per f64 op (QD-style exp without tables); delta-f32 costs {ops_delta / ops_f64:.1f}.')
