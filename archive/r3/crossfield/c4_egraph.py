"""C4: equality-saturation-style optimisation of the shared example's device equations WITH their forward-mode
derivatives. A minimal e-graph (hash-consing, union-find, congruence rebuild, rule matching, greedy extraction).
Counted: runtime operations per evaluation of all residual rows, charges and every non-zero Jacobian / capacitance
entry. Operations whose operands are all setup constants (model parameters) are free (hoisted to setup).
 (1) dense dual numbers: every source operation carries 4 derivative lanes, no pruning
 (2) symbolic forward mode with zero/one pruning + global common-subexpression elimination (hash-consing)
 (3) (2) + rewrite rules that keep every IEEE result bit (commutativity, a-b = a+(-b), sign moves)       class: exact
 (4) (3) + associativity, factoring / distribution, division by a setup constant -> multiply by its reciprocal   class: rounding
Run: python3 -I c4_egraph.py
"""
import time, itertools
t0 = time.time()
V = lambda n: ('v', n); Pm = lambda n: ('p', n); K = lambda c: ('c', float(c))
ZERO, ONE = K(0), K(1)
def add(a, b): return b if a == ZERO else a if b == ZERO else ('+', a, b)
def sub(a, b): return a if b == ZERO else ('neg', b) if a == ZERO else ('-', a, b)
def neg(a): return ZERO if a == ZERO else ('neg', a)
def mul(a, b): return ZERO if ZERO in (a, b) else b if a == ONE else a if b == ONE else ('*', a, b)
def div(a, b): return ZERO if a == ZERO else ('/', a, b)
def ex(a): return ('exp', a)
def D(t, v):
    op = t[0]
    if op == 'v': return ONE if t[1] == v else ZERO
    if op in ('p', 'c'): return ZERO
    if op == '+': return add(D(t[1], v), D(t[2], v))
    if op == '-': return sub(D(t[1], v), D(t[2], v))
    if op == 'neg': return neg(D(t[1], v))
    if op == '*': return add(mul(D(t[1], v), t[2]), mul(t[1], D(t[2], v)))
    if op == '/':
        da, db = D(t[1], v), D(t[2], v)
        return div(da, t[2]) if db == ZERO else div(sub(da, mul(t, db)), t[2])
    if op == 'exp': return mul(t, D(t[1], v))
# ---- the shared example (experiments2/shared.py), both MOS regions, written as the model author would ----
vd, ve, vo, iL, u = V('vd'), V('ve'), V('vo'), V('iL'), ('p', 'u')
RD, RE, RL, Rs, Lp, C0, a_, k, vth, lam, IS, bf, br, VT, VDD = [Pm(n) for n in 'RD RE RL Rs L C0 a k vth lam IS bf br VT VDD'.split()]
vov = sub(u, vth); clm = add(ONE, mul(lam, vd))
ID_sat = mul(mul(mul(K(0.5), k), mul(vov, vov)), clm)
ID_tri = mul(mul(k, sub(mul(vov, vd), mul(K(0.5), mul(vd, vd)))), clm)
eF = ex(div(sub(vd, ve), VT)); eR = ex(div(sub(vd, VDD), VT)); IF = mul(IS, sub(eF, ONE)); IR = mul(IS, sub(eR, ONE))
IB = add(div(IF, bf), div(IR, br)); IE = sub(mul(IF, add(ONE, div(ONE, bf))), IR)
rows = {'f0_sat': add(add(div(sub(vd, VDD), RD), ID_sat), IB), 'f0_tri': add(add(div(sub(vd, VDD), RD), ID_tri), IB),
        'f1': add(sub(div(ve, RE), IE), iL), 'f2': add(neg(iL), div(vo, RL)), 'f3': add(neg(sub(ve, vo)), mul(Rs, iL)),
        'q2': mul(C0, add(vo, mul(mul(K(0.5), a_), mul(vo, vo)))), 'q3': mul(Lp, iL)}
outs = dict(rows)
for nm, t in rows.items():
    for x in ('vd', 've', 'vo', 'iL'):
        dt = D(t, x)
        if dt != ZERO: outs[f'd{nm}/d{x}'] = dt

class EG:
    def __init__(s): s.uf = []; s.memo = {}; s.cls = {}
    def find(s, a):
        while s.uf[a] != a: s.uf[a] = s.uf[s.uf[a]]; a = s.uf[a]
        return a
    def canon(s, n):
        if n[0] in ('v', 'p', 'c'): return n
        ch = tuple(s.find(c) for c in n[1:]); return (n[0],) + (tuple(sorted(ch)) if s.comm and n[0] in ('+', '*') else ch)
    def addn(s, n):
        n = s.canon(n)
        if n in s.memo: return s.find(s.memo[n])
        i = len(s.uf); s.uf.append(i); s.memo[n] = i; s.cls[i] = {n}; return i
    def addt(s, t): return s.addn(t if t[0] in ('v', 'p', 'c') else (t[0],) + tuple(s.addt(c) for c in t[1:]))
    def union(s, a, b):
        a, b = s.find(a), s.find(b)
        if a == b: return False
        if len(s.cls[a]) < len(s.cls[b]): a, b = b, a
        s.uf[b] = a; s.cls[a] |= s.cls.pop(b); return True
    def rebuild(s):
        ch = True
        while ch:
            ch = False; new = {}
            for n, i in list(s.memo.items()):
                cn = s.canon(n); ci = s.find(i)
                if cn in new and s.find(new[cn]) != ci: s.union(new[cn], ci); ch = True
                new[cn] = s.find(ci)
            s.memo = new; s.cls = {}
            for n, i in s.memo.items(): s.cls.setdefault(s.find(i), set()).add(n)
    def setup(s):                       # classes computable from parameters and constants alone
        st = set(); ch = True
        while ch:
            ch = False
            for i, ns in s.cls.items():
                if i in st: continue
                if any(n[0] in ('p', 'c') or (n[0] != 'v' and all(s.find(c) in st for c in n[1:])) for n in ns): st.add(i); ch = True
        return st
W = {'+': 1, '-': 1, 'neg': 1, '*': 1, '/': 6, 'exp': 25}
def extract(eg, roots):
    st = eg.setup(); INF = 1e18; cost = {i: (0.0 if i in st else INF) for i in eg.cls}; best = {}
    ch = True
    while ch:
        ch = False
        for i, ns in eg.cls.items():
            if i in st: continue
            for n in ns:
                c = 0.0 if n[0] == 'v' else W[n[0]] + sum(cost[eg.find(x)] for x in n[1:])
                if c < cost[i] - 1e-12: cost[i] = c; best[i] = n; ch = True
    cnt = {}; seen = set(); stack = [eg.find(r) for r in roots]
    while stack:
        i = stack.pop()
        if i in seen or i in st: continue
        seen.add(i); n = best[i]
        if n[0] != 'v': cnt[n[0]] = cnt.get(n[0], 0) + 1; stack += [eg.find(x) for x in n[1:]]
    return cnt
def fmt(c):
    a = c.get('+', 0) + c.get('-', 0) + c.get('neg', 0); m = c.get('*', 0); d = c.get('/', 0); e = c.get('exp', 0)
    return f'add/sub/neg {a:3d}  mul {m:3d}  div {d:2d}  exp {e:2d}  | ops {a + m + d + e:3d}  weighted (div=6, exp=25) {a + m + 6 * d + 25 * e:4d}'
def saturate(eg, rounding, iters=5, cap=6000):
    for it in range(iters):
        st = eg.setup(); todo = []; C = lambda i: eg.cls[eg.find(i)]
        for i, ns in list(eg.cls.items()):
            for n in list(ns):
                op = n[0]
                if op == '-': todo.append((i, ('+', n[1], ('neg', n[2]))))
                if op == '+':
                    for x, y in ((n[1], n[2]), (n[2], n[1])):
                        for m in C(y):
                            if m[0] == 'neg': todo.append((i, ('-', x, m[1])))
                if op == 'neg':
                    for m in C(n[1]):
                        if m[0] == 'neg': todo.append((i, m[1]))
                        if m[0] == '*': todo.append((i, ('*', ('neg', m[1]), m[2]))); todo.append((i, ('*', m[1], ('neg', m[2]))))
                if op == '*':
                    for x, y in ((n[1], n[2]), (n[2], n[1])):
                        for m in C(y):
                            if m[0] == 'neg': todo.append((i, ('neg', ('*', x, m[1]))))
                if not rounding: continue
                if op == '/' and eg.find(n[2]) in st: todo.append((i, ('*', n[1], ('/', K(1), n[2]))))
                if op in ('+', '*'):
                    for x, y in ((n[1], n[2]), (n[2], n[1])):
                        for m in C(x):
                            if m[0] == op: todo.append((i, (op, m[1], (op, m[2], y)))); todo.append((i, (op, m[2], (op, m[1], y))))
                if op == '+':                                   # factoring  a*b + a*c -> a*(b+c)
                    for m1 in C(n[1]):
                        if m1[0] != '*': continue
                        for m2 in C(n[2]):
                            if m2[0] != '*': continue
                            for p, q in itertools.product((1, 2), (1, 2)):
                                if eg.find(m1[p]) == eg.find(m2[q]): todo.append((i, ('*', m1[p], ('+', m1[3 - p], m2[3 - q]))))
                if op == '*' and it < 3:                        # distribution, early iterations only
                    for x, y in ((n[1], n[2]), (n[2], n[1])):
                        for m in C(y):
                            if m[0] == '+': todo.append((i, ('+', ('*', x, m[1]), ('*', x, m[2]))))
        n0 = len(eg.memo)
        def mk(t): return t if isinstance(t, int) else eg.addn(t) if t[0] in ('v', 'p', 'c') else eg.addn((t[0],) + tuple(mk(c) for c in t[1:]))
        chg = False
        for i, t in todo:
            if len(eg.memo) > cap: break
            chg |= eg.union(i, mk(t))
        eg.rebuild()
        if not chg and len(eg.memo) == n0: break
    return it + 1, len(eg.memo), len(eg.cls)

# (1) dense duals on the source program
eg = EG(); eg.comm = False; r = [eg.addt(t) for t in rows.values()]; st = eg.setup(); seen = set(); stack = list(r); c1 = {'+': 0, '*': 0, '/': 0, 'exp': 0}; src = {}
while stack:
    i = eg.find(stack.pop())
    if i in seen or i in st: continue
    seen.add(i); n = next(iter(eg.cls[i]))
    if n[0] == 'v': continue
    src[n[0]] = src.get(n[0], 0) + 1; stack += list(n[1:]); ks = [eg.find(x) in st for x in n[1:]]; L = 4
    if n[0] in ('+', '-'): c1['+'] += 1 if any(ks) else 1 + L
    elif n[0] == 'neg': c1['+'] += 1 + L
    elif n[0] == '*': c1['*'] += (1 + L) if any(ks) else (1 + 2 * L); c1['+'] += 0 if any(ks) else L
    elif n[0] == '/':
        if ks[1]: c1['/'] += 1 + L                 # x / setup-constant stays a division in every lane (exact class)
        else: c1['/'] += 1; c1['*'] += 1 + 2 * L; c1['+'] += L
    elif n[0] == 'exp': c1['exp'] += 1; c1['*'] += L
print(f'source program (values only, {len(rows)} rows incl. both MOS regions): {fmt(src)}')
print(f'outputs with derivatives: {len(outs)} ({len(outs) - len(rows)} non-zero partials)\n')
print(f'(1) dense duals, 4 lanes, no pruning          : {fmt(c1)}')
eg = EG(); eg.comm = False; r = [eg.addt(t) for t in outs.values()]; c2 = extract(eg, r); print(f'(2) pruned forward mode + global CSE           : {fmt(c2)}   [{len(eg.memo)} e-nodes]')
eg = EG(); eg.comm = True; r = [eg.addt(t) for t in outs.values()]; eg.rebuild(); info = saturate(eg, False); c3 = extract(eg, r); print(f'(3) + exact-class rewrites                     : {fmt(c3)}   [{info[0]} iterations, {info[1]} e-nodes, {info[2]} classes]')
eg = EG(); eg.comm = True; r = [eg.addt(t) for t in outs.values()]; eg.rebuild(); info = saturate(eg, True); c4 = extract(eg, r); print(f'(4) + rounding-class rewrites (saturation)     : {fmt(c4)}   [{info[0]} iterations, {info[1]} e-nodes, {info[2]} classes]')
w = lambda c: c.get('+', 0) + c.get('-', 0) + c.get('neg', 0) + c.get('*', 0) + 6 * c.get('/', 0) + 25 * c.get('exp', 0)
print(f'\nweighted cost ratios: (1)/(2) = {w(c1)/w(c2):.2f}   (2)/(3) = {w(c2)/w(c3):.2f}   (3)/(4) = {w(c3)/w(c4):.2f}   (2)/(4) = {w(c2)/w(c4):.2f};  without the two exp: (2)/(4) = {(w(c2)-50)/(w(c4)-50):.2f}')
print(f'[{time.time() - t0:.1f} s]')
