#!/usr/bin/env python3
"""tables.py <card> <log> [...]: derived quantities from bench logs (knees, rates, break-evens). Run: python3 -I tables.py A100 raw/a100_p1.log raw/a100_p2.log raw/a100_p3.log"""
import json, sys, re, math
card = sys.argv[1]; L = []
for p in sys.argv[2:]:
    for l in open(p):
        if l.startswith('{'):
            try: L.append(json.loads(re.sub(r'\bnan\b', 'NaN', re.sub(r'\binf\b', 'Infinity', l))))
            except Exception: pass
def sel(t, **kw): return [d for d in L if d['t'] == t and all(d.get(k) == v for k, v in kw.items())]
out = {'card': card}
# lanes: knee = W where T(W) = 1.5 * min over smaller W (log-interpolated), saturation ps per pair-lane
print(f'== {card}: lanes (level kernel unless noted)')
cpu = {d['mat']: d for d in sel('lanes_cpu')}
for mat in ('sram1k', 'logic1k', 'sram10k', 'logic10k', 'asic100k'):
    for kern in ('serial', 'level'):
        for lay in ('inter', 'major'):
            r = sorted(sel('lanes', mat=mat, kern=kern, layout=lay), key=lambda d: d['W'])
            if not r: continue
            T = {d['W']: d['s'] for d in r}; T1 = T[1]; base = min(T.values()); knee = None; ws = sorted(T)
            for a, b in zip(ws, ws[1:]):
                if T[a] <= 1.5 * T1 < T[b]:
                    knee = a * (b / a) ** (math.log(1.5 * T1 / T[a]) / math.log(T[b] / T[a]))
            last = r[-1]; c = cpu.get(mat, {})
            print(f"  {mat:9s} {kern:6s} {lay:5s} T1={T1*1e3:8.2f} ms  T64/T1={T.get(64, float('nan'))/T1:5.2f}  T256/T1={T.get(256, float('nan'))/T1:5.2f}  knee(1.5x)={knee and round(knee)}  "
                  f"sat={last['ps_per_pairlane']:.1f} ps/pair-lane at W={last['W']} ({24e-9/last['ps_per_pairlane']*1e12/1e3:.2f} TB/s at 24 B)  cpu1={c.get('cpu1_s', 0)*1e3:.1f} ms  best vs cpu1={max(d['vs_cpu1'] for d in r):.1f}x  ns/pair@W1={T1/c.get('F', 1)*1e9:.1f}")
print(f'== {card}: solves, rate in (nonzero, rhs) pairs per second; depth cost at W=1')
sc = {d['mat']: d for d in sel('solve_cpu')}
for mat in ('sram10k', 'sram10knd', 'logic10k', 'asic100k'):
    c = sc.get(mat)
    if not c: continue
    print(f"  {mat}: n={c['n']} pairsU={c['pairsU']} levels row/pan16/inv16 = {c['ulevels']}/{c['pan_levels']}/{c['inv_levels']} widest supernode {c['widest_sn']}  cpu1 {c['cpu1_s']*1e3:.3f} ms ({c['cpu1_pairs_per_s']:.3g}/s), cpu 8 rhs {c['cpu8rhs_pairs_per_s']:.3g}/s")
    for form in ('Urow', 'LUrow', 'Upan16', 'Uinv16'):
        r = sorted(sel('solve', mat=mat, form=form), key=lambda d: d['W'])
        if not r: continue
        d1 = r[0]; be = next((d['W'] for d in r if d['vs_cpu1'] >= 1), None)
        print(f"    {form:7s} W=1: {d1['s']*1e3:7.3f} ms ({d1['us_per_level']:.1f} us/level, {1/d1['vs_cpu1']:.1f}x slower than cpu1)  first W beating cpu1: {be}  " + '  '.join(f"W{d['W']}:{d['pair_rhs_per_s']:.2e}" for d in r if d['W'] >= 256))
print(f'== {card}: device stand-in')
for prec in ('f64', 'f32'):
    c = sel('mos_cpu', prec=prec); r = sorted(sel('mos', prec=prec), key=lambda d: d['n'])
    if not r or not c: continue
    c = c[0]; d1 = r[0]
    def cross(key):
        for a, b in zip(r, r[1:]):
            if a[key] < 1 <= b[key]: return round(a['n'] * (b['n'] / a['n']) ** (math.log(1 / a[key]) / math.log(b[key] / a[key])))
    print(f"  {prec}: cpu1 {c['cpu1_ns_per_inst']:.0f} ns/inst, cpu{c['threads']} {c['cpuN_ns_per_inst']:.0f}; gpu n=1 kernel {d1['kernel_us']:.1f} us (empty {d1['empty_us']:.1f}) -> thread slowdown {(d1['kernel_us']-d1['empty_us'])*1e3/c['cpu1_ns_per_inst']:.1f}x; roundtrip n=1 {d1['roundtrip_us']:.1f} us; "
          f"asymptote {r[-1]['gpu_ns_per_inst']:.2f} ns/inst; break-even vs cpu1 kernel {cross('cpu1_over_gpu_kernel')}, roundtrip {cross('cpu1_over_gpu_roundtrip')}; vs cpu{c['threads']} roundtrip {cross('cpuN_over_gpu_roundtrip')}")
print(f'== {card}: gemm')
for d in sel('gemm'):
    print(f"  {d['kind']:11s} {d.get('tag') or '':10s} n={d['n']:6d} status={d['status']} {d.get('gflops') or d.get('gops'):10.1f} G/s  s={d['s']:.4g} [{d['s_lo']:.4g},{d['s_hi']:.4g}] relerr={d.get('probe_relerr')}")
